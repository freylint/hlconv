# OpenClaw AI assistant gateway (per-user systemd service).
# Marked insecure in nixpkgs for LLM prompt-injection risk; allowed by exact
# version in ../../flake.nix.
{
  lib,
  pkgs,
  ...
}: let
  # Explicit state dir so service and CLI agree and never point into /nix/store.
  stateDir = "%h/.openclaw";
in {
  home.packages = [
    # CLI for `openclaw onboard` and `openclaw doctor`.
    pkgs.openclaw
  ];

  systemd.user.services.openclaw = {
    Unit = {
      Description = "OpenClaw AI assistant gateway";
      Documentation = ["https://openclaw.ai" "https://github.com/openclaw/openclaw"];
      After = ["network-online.target"];
      Wants = ["network-online.target"];

      # Cap retries: gateway exits 78 until `openclaw onboard` sets gateway.mode=local.
      StartLimitIntervalSec = 300;
      StartLimitBurst = 5;
    };

    Service = {
      # Run foreground gateway; force loopback bind so editable config cannot widen it.
      ExecStart = "${lib.getExe pkgs.openclaw} gateway run --bind loopback";

      Environment = [
        # Disable self-updates/auto-install inside the read-only /nix/store package.
        "OPENCLAW_NIX_MODE=1"
        # Set explicitly per upstream Nix guidance.
        "OPENCLAW_STATE_DIR=${stateDir}"
        "OPENCLAW_CONFIG_PATH=${stateDir}/openclaw.json"
      ];

      # Optional env file for secrets (keeps tokens out of /nix/store).
      EnvironmentFile = "-%h/.config/openclaw/env";

      Restart = "on-failure";
      RestartSec = 5;

      # Leave $HOME writable; tighten access via openclaw's sandbox and tool policy.
    };

    Install.WantedBy = ["default.target"];
  };

  # Run `openclaw onboard` once by hand to create ~/.openclaw state.
}
