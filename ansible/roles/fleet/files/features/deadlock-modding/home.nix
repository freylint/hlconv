# Deadlock mod tools: Source 2 extraction, VPK packing, Blender add-ons, and Wine.
# Also uses ../gaming/home.nix (mod manager, Proton) and ../../systems/tweaks.nix (vm.max_map_count).
{
  config,
  lib,
  pkgs,
  ...
}: let
  blenderSeries = lib.versions.majorMinor pkgs.blender.version;
  blenderDir = "blender/${blenderSeries}/scripts";
  enableBlenderAddon = module: ''
    import bpy


    def register():
        if "${module}" not in bpy.context.preferences.addons:
            bpy.context.preferences.addons.new().module = "${module}"


    def unregister():
        pass
  '';

  # Pinned SourceIO release archive. Bump version and hash together.
  sourceioVersion = "6.1.0";
  sourceioSrc = pkgs.fetchzip {
    url = "https://github.com/REDxEYE/SourceIO/releases/download/${sourceioVersion}/SourceIO.zip";
    hash = "sha256-0EyB5VsyzGYTILRXTdOfUBv0zd7rMtR6UEYxsERqLwg=";
  };

  # Patch bundled native lib to load libstdc++.so.6 from the Nix store.
  sourceio =
    pkgs.runCommand "sourceio-${sourceioVersion}" {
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

  py = pkgs.python3Packages;
  mcpForBlender = py.buildPythonApplication {
    pname = "mcp-for-blender";
    version = "2.7.0";
    pyproject = true;
    src = mcpForBlenderSrc;
    build-system = [py.setuptools];
    dependencies = [
      py.mcp_1
      py.httpx
    ];
    doCheck = false;
    meta.mainProgram = "mcp-for-blender";
  };
in {
  home.packages = [
    # Source 2 decompiler CLI and VPK packer (vpkedit, vpkeditcli).
    pkgs.source2viewer-cli
    pkgs.vpkedit

    # 3D modeling (SourceIO and MCP add-ons are linked below).
    pkgs.blender
    mcpForBlender

    # Wine and Proton helpers for Windows tools (CSDK, resourcecompiler, Source2Viewer GUI).
    pkgs.wineWow64Packages.stable
    pkgs.winetricks
    pkgs.protontricks

    # Texture and media helpers.
    pkgs.krita
    pkgs.imagemagick
    pkgs.ffmpeg
  ];

  # Link and enable Blender add-ons at startup.
  xdg.configFile = {
    "${blenderDir}/addons/SourceIO".source = sourceio;
    "${blenderDir}/startup/enable_sourceio.py".text = enableBlenderAddon "SourceIO";
    "${blenderDir}/addons/blender_mcp.py".source = "${mcpForBlenderSrc}/addon.py";
    "${blenderDir}/startup/enable_blender_mcp.py".text = enableBlenderAddon "blender_mcp";
  };

  # Register Blender in Home Manager's shared MCP server list.
  programs.mcp = {
    enable = true;
    servers.blender = {
      command = lib.getExe mcpForBlender;
      env.BLENDER_MCP_DISABLE_TELEMETRY = "1";
    };
  };

  # Cache dir for single-file .NET apps (like Source2Viewer.exe) under Wine.
  # Set via systemd.user.sessionVariables so GUI launches inherit it.
  systemd.user.sessionVariables.DOTNET_BUNDLE_EXTRACT_BASE_DIR = "${config.home.homeDirectory}/.cache/dotnet_bundle_extract";
}
