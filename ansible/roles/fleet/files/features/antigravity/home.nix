# Google Antigravity, as a home-manager module. It mirrors the two Claude
# modules in one file: a window (../ai/home.nix) and a terminal tool
# (../claude-code/home.nix).
{
  config,
  lib,
  pkgs,
  ...
}: let
  # Pinned version; see ../../../../../../docs/upstream-pins.md.
  # To update:
  #   curl -sS https://open-vsx.org/api/ms-python/vscode-python-envs
  #   nix store prefetch-file <files.download url>
  pythonEnvsVersion = "1.20.1";
  pythonEnvs = pkgs.vscode-utils.buildVscodeMarketplaceExtension {
    mktplcRef = {
      publisher = "ms-python";
      name = "vscode-python-envs";
      version = pythonEnvsVersion;
    };
    vsix = pkgs.fetchurl {
      url = "https://open-vsx.org/api/ms-python/vscode-python-envs/${pythonEnvsVersion}/file/ms-python.vscode-python-envs-${pythonEnvsVersion}.vsix";
      hash = "sha256-7didWN7hAD0YCOyJ157gJddMS3W5g8m82Gl/JxN3Wi4=";
    };
  };

  extensions =
    (with pkgs.vscode-extensions; [
      # Ansible and its YAML support.
      redhat.ansible
      redhat.vscode-yaml
      # Jinja2 templates.
      samuelcolvin.jinjahtml
      # Nix syntax and language support.
      jnoortheen.nix-ide
      # Python language support (also needed by redhat.ansible).
      ms-python.python
      # Bash language support on top of the built-in shellscript grammar.
      mads-hartmann.bash-ide-vscode
    ])
    ++ [pythonEnvs];

  extensionDir = ".antigravity-ide/extensions";
  extensionFiles = lib.listToAttrs (map (ext: {
      name = "${extensionDir}/${ext.vscodeExtUniqueId}";
      value.source = "${ext}/share/vscode/extensions/${ext.vscodeExtUniqueId}";
    })
    extensions);
in {
  # Both of these are unfree. allowUnfree is set in ../../systems/base.nix.
  home.packages = [
    # The editor. Use the plain package so its built-in terminal runs on the
    # host instead of inside a bubblewrap FHS sandbox, where NoNewPrivs blocks
    # sudo and hides /etc/NIXOS. The FHS build is pkgs.antigravity-ide-fhs.
    pkgs.antigravity-ide
  ];

  # Link declared extensions into Antigravity IDE's extensions folder so
  # manually installed extensions still work too.
  home.file =
    extensionFiles
    // {
      "${extensionDir}/.extensions-immutable.json" = {
        text = pkgs.vscode-utils.toExtensionJson extensions;
        onChange = ''
          run rm $VERBOSE_ARG -f "${config.home.homeDirectory}/${extensionDir}"/{extensions.json,.init-default-profile-extensions}
          verboseEcho "Regenerating Antigravity IDE extensions.json"
          run ${lib.getExe pkgs.antigravity-ide} --list-extensions > /dev/null
        '';
      };
    };

  # The terminal agent (`agy`) and shared MCP config (~/.gemini/config/mcp_config.json).
  programs.antigravity-cli = {
    enable = true;
    enableMcpIntegration = true;
    mutableSettings = true;
  };
}
