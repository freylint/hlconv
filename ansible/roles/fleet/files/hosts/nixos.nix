# Host 'nixos' NixOS module (picked up automatically by ../flake.nix).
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
  imports = [
    # System modules (in merge order), then host hardware.
    ../systems/base.nix
    ../systems/desktop.nix
    ../systems/tweaks.nix

    ../systems/hardware-nixos.nix

    # Shared home-manager defaults and per-user modules (system and home config together).
    ../users
    ../users/gen.nix
    ../users/media.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  networking.hostName = "nixos";

  # NixOS install release; keep pinned to 26.05 even on unstable.
  system.stateVersion = "26.05";

  time.timeZone = "America/New_York";

  # Zen kernel for lower desktop and gaming latency.
  boot.kernelPackages = pkgs.linuxPackages_zen;

  # Host-level options needed by user features below.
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
      # Appended after groups in ../users/gen.nix.
      extraGroups = lib.mkAfter ["gamemode" "networkmanager"];
    };
    # media drives NetworkManager through the vpn feature only.
    media.extraGroups = ["networkmanager"];
  };

  # No autologin; tuigreet remembers the last user and session.

  # Per-user home-manager modules.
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
