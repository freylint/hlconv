# Deadlock mod development: Source 2 asset extraction, VPK packing, Blender,
# and Wine for Windows-only Valve compilers (CSDK / resourcecompiler.exe).
#
# This is a home-manager module, imported per account.
#
# Two pieces this workflow also uses live elsewhere:
#   - `deadlock-mod-manager`, `steam-run`, and `proton-ge-bin` come from
#     ../gaming/home.nix.
#   - `vm.max_map_count` is raised in ../../systems/tweaks.nix.
{
  config,
  lib,
  pkgs,
  ...
}: let
  blenderSeries = lib.versions.majorMinor pkgs.blender.version;

  # Pinned SourceIO release archive. Bump version and hash together.
  sourceioSrc = pkgs.fetchzip {
    url = "https://github.com/REDxEYE/SourceIO/releases/download/6.1.0/SourceIO.zip";
    hash = "sha256-0EyB5VsyzGYTILRXTdOfUBv0zd7rMtR6UEYxsERqLwg=";
  };

  # Patch the bundled Linux native library so libstdc++.so.6 resolves from the
  # Nix store instead of a global FHS path.
  sourceio =
    pkgs.runCommand "sourceio-6.1.0" {
      nativeBuildInputs = [pkgs.patchelf];
    } ''
      cp -r --no-preserve=mode ${sourceioSrc} "$out"
      chmod -R u+w "$out"
      chmod u+x "$out/library/utils/pylib/linux/pylib.abi3.so"
      patchelf --add-rpath "${lib.makeLibraryPath [pkgs.stdenv.cc.cc.lib]}" \
        "$out/library/utils/pylib/linux/pylib.abi3.so"
    '';

  # Pinned ahujasid/mcp-for-blender (v2.7.0). Bump rev and hash together.
  mcpForBlenderSrc = pkgs.fetchFromGitHub {
    owner = "ahujasid";
    repo = "mcp-for-blender";
    rev = "ed60f22a78d1a30e57178622092dcb6bda0fa9e6";
    hash = "sha256-An2Q/TllSa+lcvps1WiwnKjO7bKNMXumkhGHcxmxloI=";
  };

  mcpForBlender = pkgs.python3Packages.buildPythonApplication {
    pname = "mcp-for-blender";
    version = "2.7.0";
    pyproject = true;
    src = mcpForBlenderSrc;
    build-system = [pkgs.python3Packages.setuptools];
    dependencies = [
      pkgs.python3Packages.mcp_1
      pkgs.python3Packages.httpx
    ];
    doCheck = false;
    meta.mainProgram = "mcp-for-blender";
  };
in {
  home.packages = with pkgs; [
    # Source 2 asset decompiler (CLI) and VPK GUI/CLI packer (`vpkedit` and
    # `vpkeditcli`).
    source2viewer-cli
    vpkedit

    # 3D modeling. The SourceIO and MCP for Blender add-ons are installed and
    # enabled below.
    blender
    mcpForBlender

    # Wine and Proton helpers for Windows-only tools like CSDK,
    # `resourcecompiler.exe`, and the `Source2Viewer.exe` GUI.
    wineWow64Packages.stable
    winetricks
    protontricks

    # Texture and media helpers.
    krita
    imagemagick
    ffmpeg
  ];

  # SourceIO add-on for Blender, linked into Blender's user scripts folder and
  # enabled at startup before Blender loads add-ons.
  xdg.configFile."blender/${blenderSeries}/scripts/addons/SourceIO".source = sourceio;
  xdg.configFile."blender/${blenderSeries}/scripts/startup/enable_sourceio.py".text = ''
    import bpy


    def register():
        if "SourceIO" not in bpy.context.preferences.addons:
            bpy.context.preferences.addons.new().module = "SourceIO"


    def unregister():
        pass
  '';

  # MCP for Blender add-on, linked into Blender's user scripts folder and
  # enabled at startup.
  xdg.configFile."blender/${blenderSeries}/scripts/addons/blender_mcp.py".source = "${mcpForBlenderSrc}/addon.py";
  xdg.configFile."blender/${blenderSeries}/scripts/startup/enable_blender_mcp.py".text = ''
    import bpy


    def register():
        if "blender_mcp" not in bpy.context.preferences.addons:
            bpy.context.preferences.addons.new().module = "blender_mcp"


    def unregister():
        pass
  '';

  # Register Blender in Home Manager's shared MCP server list.
  programs.mcp = {
    enable = true;
    servers.blender = {
      command = lib.getExe mcpForBlender;
      env.BLENDER_MCP_DISABLE_TELEMETRY = "1";
    };
  };

  # Needed when running single-file .NET apps like `Source2Viewer.exe` under
  # Wine, so bundle extraction does not fail on missing Windows temp paths.
  #
  # Uses `systemd.user.sessionVariables` rather than `home.sessionVariables`
  # because the greeter does not source `hm-session-vars.sh` (see
  # ../gaming/home.nix).
  systemd.user.sessionVariables.DOTNET_BUNDLE_EXTRACT_BASE_DIR = "${config.home.homeDirectory}/.cache/dotnet_bundle_extract";
}
