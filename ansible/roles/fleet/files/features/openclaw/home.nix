# OpenClaw: a self-hosted AI assistant gateway, run as a systemd *user*
# service. This is a home-manager module, imported per account by
# ../../fleet.nix, out of the feature list in that host's ../../hosts/ target,
# which names this file.
#
# It is a user service for three reasons. All its state lives under $HOME: the
# config, the sessions and the memory. It is driven through a chat app the
# account owns. And an agent acting for a person should run as that person. That
# makes it a tier-5 feature, so the `media` account does not get it.
#
# A user unit stops when its session ends, which is wrong for an assistant that
# should always be up. The `linger` capability keeps it running. The feature
# asks for it and the capability bus grants it. That bus's body is written in
# ../../../meta/capabilities.yml.
#
# Now the insecure flag. nixpkgs marks this package insecure:
#
#   "Project uses LLMs to parse untrusted content, making it vulnerable to
#    prompt injection, while having full access to system by default."
#
# ../../nixpkgs-config.nix allows it by name, pinned to the exact version, so a
# bump fails loudly instead of inheriting the pass. The risk is accepted and
# still open. Nothing in this module makes prompt injection impossible. What
# limits it is openclaw's own machinery, meaning bind mode, auth, its sandbox
# and its tool policy, plus running as one ordinary account instead of root.
{
  lib,
  pkgs,
  ...
}: let
  # This is ~/.openclaw by default. It is named here because the service and
  # the CLI have to agree on it, and because upstream's Nix guidance says to set
  # it out loud, so runtime state cannot end up pointing at a store path.
  stateDir = "%h/.openclaw";
in {
  home.packages = [
    # The CLI, for `openclaw onboard` and `openclaw doctor`. The service below
    # runs this same store path. The package also symlinks `moltbot` and
    # `clawdbot`, which are what this project used to be called.
    pkgs.openclaw
  ];

  systemd.user.services.openclaw = {
    Unit = {
      Description = "OpenClaw AI assistant gateway";
      Documentation = ["https://openclaw.ai" "https://github.com/openclaw/openclaw"];
      After = ["network-online.target"];
      Wants = ["network-online.target"];

      # The restart count is capped on purpose. The gateway refuses to start
      # until `gateway.mode=local` is in its config. That is an upstream safety
      # rail doing its job:
      #
      #   Missing config. Run `openclaw setup` or set gateway.mode=local
      #   (or pass --allow-unconfigured).
      #   exit 78
      #
      # 78 is EX_CONFIG, so it counts as a real failure, and the
      # `Restart=on-failure` below does fire. With no cap, that is a retry every
      # five seconds forever, which buries the one line that says why. Five
      # tries in five minutes instead, then systemd gives up and the unit sits
      # in `failed`, where `systemctl --user status openclaw` shows the reason.
      #
      # `on-failure` fits better here than `always`. You would only need
      # `always` if the daemon exited 0 on a bad config, and then nobody would
      # notice at all.
      StartLimitIntervalSec = 300;
      StartLimitBurst = 5;
    };

    Service = {
      # `gateway run` is the process that stays in the foreground. Stay away
      # from `openclaw daemon` and `openclaw gateway install`. Those are
      # service-lifecycle commands that write a systemd unit of their own,
      # which would fight this one and outlive a `deploy` that no longer wanted
      # it.
      #
      # --bind loopback is written out even though it is the default. The
      # default lives in editable config this flake does not own, and an edit
      # there would widen the listener with no warning. Upstream also refuses
      # to bind beyond loopback without auth, so this is extra safety.
      #
      # No --allow-unconfigured. That flag is for quick and dev runs. It starts
      # the gateway without the `gateway.mode=local` the config is supposed to
      # carry, which turns a clear "you have not onboarded" failure into a
      # service running in a state upstream calls unconfigured.
      #
      # No --port either. It defaults to 18789 from the config, and pinning it
      # here would make this file a second place that has to agree with
      # openclaw.json about a number. The bind address has a security
      # consequence. The port does not.
      ExecStart = "${lib.getExe pkgs.openclaw} gateway run --bind loopback";

      Environment = [
        # Predictable mode. It turns off auto-install and anything that
        # rewrites the package, and it makes a missing dependency print
        # Nix-specific advice instead of trying to install itself. A package in
        # /nix/store cannot update itself, so without this the failure is just
        # confusing.
        "OPENCLAW_NIX_MODE=1"
        # Written out rather than worked out, as upstream's Nix guidance
        # asks.
        "OPENCLAW_STATE_DIR=${stateDir}"
        "OPENCLAW_CONFIG_PATH=${stateDir}/openclaw.json"
      ];

      # Credentials reach the gateway as a file. This module never holds the
      # value itself. A bot token or provider key written here would sit in
      # /nix/store, which anyone can read and which never goes away. That is why
      # ../../../tasks/secrets.yml is shaped the way it is: Ansible may place a
      # file, and the flake may only name its path.
      #
      # The `-` in front makes the file optional. openclaw also supports
      # SecretRefs, which keep credentials out of openclaw.json itself. Either
      # way is fine, and neither puts a secret in the store.
      EnvironmentFile = "-%h/.config/openclaw/env";

      Restart = "on-failure";
      RestartSec = 5;

      # This is left unhardened on purpose: no ProtectSystem, no ProtectHome.
      # The agent's job is to act on this account's files for this account, so
      # sandboxing it away from $HOME would leave a service that runs and
      # cannot do its job. Tighten things in openclaw's own sandbox and
      # tool-policy layers instead. The package's warning is about prompt
      # injection, not about which files it can reach.
    };

    Install.WantedBy = ["default.target"];
  };

  # `openclaw onboard` is left out on purpose.
  #
  # Onboarding writes `gateway.mode=local`, picks a model provider and a chat
  # channel, and stores credentials. Doing that from an activation script would
  # mean either baking those choices into the store, or letting activation
  # change state it cannot roll back.
  #
  # Until somebody runs it once by hand, the unit stays in `failed`. The
  # account's ~/.openclaw state is the one thing here the flake does not own.
}
