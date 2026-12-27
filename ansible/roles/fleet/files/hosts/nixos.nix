# The machine called 'nixos'.
#
# A PLAIN NixOS module. It imports the systems it is built from and sets its own
# options, the way any NixOS configuration does. ../flake.nix sweeps this
# directory, so this file existing is what makes `nixosConfigurations.nixos`
# exist, and adding a machine is adding a file beside it.
#
# There is no composer any more. This used to be GENERATED, by
# the host template that used to render this, out of YAML and 853 lines of Ansible that
# resolved a role into systems, grew capability grants from whoever requested
# them, and sorted the background units. .the composer then turned that into a
# module list through a capability bus with tiers. All of it described things
# the module system describes on its own, so what it produced is written out
# here instead, once, where it can be read.
#
# What that costs: the derived lists are now maintained by hand. Adding the
# `gaming` feature to an account means also granting the 32-bit graphics and
# GameMode it needs, and adding its units to the background list in
# ../systems/tweaks.nix. The composer did that bookkeeping. What it cost in
# exchange was two languages holding the same facts, and a generated file that
# looked authored.
{
  pkgs,
  inputs,
  lib,
  ...
}: let
  # Hold a sleep and idle block lock whenever no real display is connected.
  # Writeback connectors are ignored because they are virtual DRM outputs.
  stayAwakeWithoutDisplay = pkgs.writeShellApplication {
    name = "stay-awake-without-display";
    runtimeInputs = with pkgs; [coreutils procps systemd];
    text = ''
      drm_dir="''${STAY_AWAKE_DRM_DIR:-/sys/class/drm}"
      inhibit_pid=""

      has_display() {
        local status_file state
        for status_file in "$drm_dir"/card*-*/status; do
          [[ -r "$status_file" ]] || continue
          case "$status_file" in
            *-Writeback-*/status) continue ;;
          esac
          state="$(cat "$status_file" 2>/dev/null || true)"
          if [[ "$state" == "connected" ]]; then
            return 0
          fi
        done
        return 1
      }

      stop_inhibit() {
        if [[ -n "$inhibit_pid" ]]; then
          pkill -TERM -P "$inhibit_pid" 2>/dev/null || true
          kill -TERM "$inhibit_pid" 2>/dev/null || true
          wait "$inhibit_pid" 2>/dev/null || true
          inhibit_pid=""
        fi
      }

      reconcile() {
        if has_display; then
          if [[ -n "$inhibit_pid" ]]; then
            stop_inhibit
            echo "Display connected; released sleep inhibitor."
          fi
        else
          if [[ -n "$inhibit_pid" ]] && ! kill -0 "$inhibit_pid" 2>/dev/null; then
            wait "$inhibit_pid" 2>/dev/null || true
            inhibit_pid=""
          fi
          if [[ -z "$inhibit_pid" ]]; then
            systemd-inhibit \
              --what=sleep:idle \
              --who="stay-awake-without-display" \
              --why="No display connected" \
              --mode=block \
              sleep infinity &
            inhibit_pid=$!
            echo "No display connected; holding sleep inhibitor (pid $inhibit_pid)."
          fi
        fi
      }

      trap stop_inhibit EXIT INT TERM

      reconcile

      while true; do
        while true; do
          rc=0
          line=""
          IFS= read -r -t 30 line || rc=$?
          if [[ "$rc" -eq 0 ]]; then
            if [[ "$line" == *"drm"* ]]; then
              reconcile
            fi
          elif [[ "$rc" -gt 128 ]]; then
            reconcile
          else
            break
          fi
        done < <(udevadm monitor --udev --subsystem-match=drm)
        reconcile
        sleep 2
      done
    '';
  };
in {
  # Tier 1 used to order these. They are just imports: the fleet's own systems,
  # then this machine's hardware. Module order still matters for list-valued
  # options, so the order is the one the role declared.
  imports = [
    # The fleet's own systems, then this machine's hardware.
    ../systems/base.nix
    ../systems/desktop.nix
    ../systems/tweaks.nix

    ../systems/hardware-nixos.nix

    # The home-manager settings every account gets, then one module per
    # account. These are SYSTEM modules: ../users/gen.nix declares the user and
    # its home-manager config together, which is why it is imported here and
    # not into `home-manager.users` below.
    ../users
    ../users/gen.nix
    ../users/media.nix
  ];

  # The architecture this machine is. `fleet.host` used to set this from a
  # `system` argument; a plain module sets the option directly.
  nixpkgs.hostPlatform = "x86_64-linux";

  networking.hostName = "nixos";

  # NixOS' own compatibility marker: a fact about when this machine was
  # installed, so it never follows the channel. ../flake.nix is on
  # nixos-unstable and this stays at 26.05 on purpose.
  system.stateVersion = "26.05";

  time.timeZone = "America/New_York";

  # linux-zen. ../systems/tweaks.nix explains what the zen patchset buys and
  # what it costs, and reads nothing to find out which kernel it got.
  boot.kernelPackages = pkgs.linuxPackages_zen;

  # What the capability bus used to grant, written where it is asked for.
  #
  # Each line below existed as a `capabilities.<name>.config` function, granted
  # only if some feature or account requested it. The request graph is gone;
  # these are the grants it produced for this machine. The feature that wants
  # each one is named so a removed feature takes its grant with it.
  #
  # 32-bit graphics, for the 32-bit Steam client and most games (gaming).
  hardware.graphics.enable32Bit = true;

  # The GameMode daemon (gaming). ../systems/tweaks.nix configures it; this
  # turns it on and puts the accounts that play in its group.
  programs.gamemode.enable = true;

  # The Sunshine game-stream host (sunshine), with the access it needs to
  # capture a screen.
  services.sunshine = {
    enable = true;
    capSysAdmin = true;
    openFirewall = true;
  };

  # Passwordless sudo, for the accounts that asked for it.
  security.sudo.extraRules = [
    {
      users = ["gen"];
      commands = [
        {
          command = "ALL";
          options = ["NOPASSWD"];
        }
      ];
    }
  ];

  users.users = {
    # linger keeps gen's systemd user units running without a login session,
    # which openclaw and journal-agent need. The groups are gamemode (gaming)
    # and networkmanager (vpn).
    gen = {
      linger = true;
      # mkAfter so these land AFTER the groups ../users/gen.nix sets, which is
      # the order the capability bus produced when it appended them. Group
      # membership is a set, so the order changes nothing a user can see; it
      # keeps the derivation identical to the composed one, which is how this
      # refactor was checked.
      extraGroups = lib.mkAfter ["gamemode" "networkmanager"];
    };
    # media drives NetworkManager through the vpn feature only.
    media.extraGroups = ["networkmanager"];
  };

  # No autologin, and no defaultSession.
  #
  # ../systems/desktop.nix runs greetd with tuigreet, and
  # tuigreet is asked for `--remember --remember-user-session`, so it reopens on
  # the account and session that last worked. Logging in is one Enter press.
  #
  # This IS a behaviour change, and it is deliberate. The old arrangement was
  # "autologin gen, but only if gen logged in last", built as a unit that read
  # the old greeter's state file and wrote a drop-in. greetd's own autologin is
  # `initial_session`, which logs in on every boot with no condition, so the
  # old behaviour cannot be reproduced exactly.
  #
  # It is also what broke this machine once. Autologin never shows the greeter,
  # so when a second session was installed there was no way to reach it. A
  # greeter you can see, that remembers what you picked, costs one keypress and
  # cannot fail that way.

  # The accounts, and the per-account features each one gets.
  #
  # `imports` is an ordinary home-manager module list. The order is the one the
  # account authored, because list-valued options merge in module order.
  home-manager.users = {
    gen = {
      imports = [
        inputs.nvf.homeModules.default
        ../features/dev/home.nix
        ../features/gaming/home.nix
        ../features/ai/home.nix
        ../features/claude-code/home.nix
        ../features/antigravity/home.nix
        ../features/journal-agent/home.nix
        ../features/communications/home.nix
        ../features/nvf/home.nix
        ../features/openclaw/home.nix
        ../features/vpn/home.nix
        ../features/sunshine/home.nix
        ../features/quarto/home.nix
        ../features/deadlock-modding/home.nix
      ];
      # The same release as the system, so the two cannot drift.
      home.stateVersion = "26.05";
    };
    media = {
      imports = [../features/vpn/home.nix];
      home.stateVersion = "26.05";
    };
  };

  # Keep this PC awake when no display is connected, so headless runs do not sleep.
  systemd.services.stay-awake-without-display = {
    description = "Keep this PC awake when no display is connected";
    after = ["dbus.socket" "systemd-logind.service" "systemd-udevd.service"];
    wants = ["systemd-logind.service"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "simple";
      ExecStart = lib.getExe stayAwakeWithoutDisplay;
      Restart = "always";
      RestartSec = "2s";
    };
  };
}
