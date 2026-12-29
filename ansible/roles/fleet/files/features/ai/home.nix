# Desktop AI apps (Claude Desktop and Chrome). CLI lives in ../claude-code/home.nix.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  enabledMcpServers =
    lib.filterAttrs (
      _: server:
        (server.enabled or null) != false && (server.disabled or false) != true
    )
    config.programs.mcp.servers;

  mcpServers =
    lib.mapAttrs (
      name: server:
        lib.hm.mcp.transformMcpServer {
          inherit server;
          exclude = ["enabled"];
          extraTransforms = [
            (lib.hm.mcp.wrapEnvFilesCommand {inherit pkgs name;})
          ];
        }
    )
    enabledMcpServers;

  jsonFormat = pkgs.formats.json {};
in {
  # Both of these are unfree (allowUnfree is set in ../../flake.nix via ../../systems/base.nix).
  home.packages = [
    # From claude-desktop flake input in ../../flake.nix (uses /dev/kvm for Cowork VM).
    inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system}.default

    # Chrome for assistant extensions (Firefox stays the default in ../../systems/base.nix).
    pkgs.google-chrome
  ];

  # Merge shared MCP servers into Claude Desktop's writable config.
  home.activation.claudeDesktopMcp = lib.mkIf (config.programs.mcp.enable && mcpServers != {}) (
    lib.hm.dag.entryAfter ["linkGeneration"] (
      lib.hm.generators.mkImpureConfigMerger {
        inherit pkgs;
        format = "json";
        empty = "{}";
        jqOperation = "$dynamic * $static";
        path = "${config.xdg.configHome}/Claude/claude_desktop_config.json";
        staticSettings = jsonFormat.generate "claude-desktop-mcp.json" {inherit mcpServers;};
        mode = "600";
      }
    )
  );
}
