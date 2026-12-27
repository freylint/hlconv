# AI: desktop assistants, plus the browser they plug into. This is a
# home-manager module, imported by the users who want them. The Claude Code
# CLI is a terminal tool, so it has its own module
# (../claude-code/home.nix). This module is for assistants with a window.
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
  # Both of these are unfree. allowUnfree is set in ../../systems/base.nix.
  home.packages = [
    # This does not come from nixpkgs. Anthropic's Linux build is a beta
    # shipped only as a .deb, so it comes from the claude-desktop flake input
    # pinned in ../../flake.lock. See the comment on that input in
    # ../../flake.nix.
    #
    # Computer use, which Anthropic calls "Cowork", runs the agent in a local
    # VM. The packaging patches the app so it finds the QEMU, firmware and
    # virtiofsd Nix provides. On this host the CPU supports AMD-V and /dev/kvm
    # is mode 0666, so nobody needs to be in a kvm group. If a later kernel or
    # udev change tightens that mode, add "kvm" to this user's extraGroups in
    # ../../users/gen.nix.
    inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system}.default

    # Google's own build, not the open-source `chromium` package. The two
    # install side by side and keep separate profiles. Firefox stays the
    # machine-wide browser (programs.firefox in ../../systems/base.nix).
    # Chrome is here for assistant extensions that ship only for it.
    #
    # It starts under XWayland by default. For real Wayland, set
    # chrome://flags#ozone-platform-hint to "auto" inside the app. That is a
    # runtime preference, and this file cannot set it.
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
