# Gaming latency and scheduling tweaks (per-user Steam and wrappers live in ../features/gaming/home.nix).
{
  lib,
  pkgs,
  ...
}: let
  # Units de-weighted while a game runs (`app-steam@*` stays out so games are not throttled;
  # `app-Deadlock*` is the mod manager).
  backgroundUnits = [
    "app-Deadlock*"
    "app-code@*.service"
    "app-firefox@*.service"
    "dbus-*-org.freedesktop.Notifications@0.service"
    "journal-agent.service"
    "openclaw.service"
  ];

  # GameMode hook that lowers CPUWeight and MemoryHigh on background apps during gameplay.
  # Leaves the compositor and Steam game scopes alone.
  gameThrottle = pkgs.writeShellApplication {
    name = "game-throttle";
    runtimeInputs = [
      pkgs.systemd
    ];
    text = ''
            # Runs as the playing user via user gamemoded.
            if [ "$1" = start ]; then
              weight=20
              # Throttle background RAM into zram under MemoryHigh without OOM-killing.
              memhigh=15%
              # Pause coredump tracing during games; || true so a failure does not block GameMode.
              systemctl start game-coredump-quiet.service || true
            else
              # Restore systemd default CPUWeight (100).
              weight=100
              # Restore systemd default MemoryHigh.
              memhigh=infinity
              systemctl stop game-coredump-quiet.service || true
            fi

            # Match PIDs by argv[0] in bash (comm is capped at 15 chars and Nix wraps binaries).
            # Strip Electron args, leading path/dot, and `-wrapped` suffix.
            pids_of() {
              local proc arg0
              for proc in /proc/[0-9]*; do
                [ -r "$proc/cmdline" ] || continue
                IFS= read -rd "" arg0 <"$proc/cmdline" 2>/dev/null || continue
                arg0=''${arg0%% *}
                arg0=''${arg0##*/}
                arg0=''${arg0#.}
                arg0=''${arg0%-wrapped}
                [ "$arg0" = "$1" ] && printf '%s\n' "''${proc##*/}"
              done
            }

            scope_of() {
              local line
              # Read cgroup v2 path using bash builtin (coreutils is not in PATH).
              IFS= read -r line <"/proc/$1/cgroup" 2>/dev/null || return 0
              # The last part of the cgroup path.
              line=''${line##*/}
              [ -n "$line" ] || return 0
              case $line in
                # Never throttle Steam game scopes.
                app-steam-app*) return 0 ;;
              esac
              printf '%s\n' "$line"
            }

            for glob in ${lib.escapeShellArgs backgroundUnits}; do
              # Omit --type=service so transient scopes match too; || true keeps pipefail safe.
              units=$(systemctl --user list-units --state=running \
                        --no-legend --plain "$glob") || true

              # For app-<name>* entries, also look up matching processes by binary name.
              case $glob in
                app-*)
                  app=''${glob#app-}
                  app=''${app%%@*}
                  app=''${app%%.*}
                  app=''${app%%\**}
                  if [ -n "$app" ]; then
                    for pid in $(pids_of "$app"); do
                      units="$units
      $(scope_of "$pid")"
                    done
                  fi
                  ;;
              esac
              # Parse unit names in bash (no cut in PATH) and deduplicate to stay within GameMode's 10s timeout.
              seen=""
              while read -r unit _; do
                [ -n "$unit" ] || continue
                case " $seen " in
                  *" $unit "*) continue ;;
                esac
                seen="$seen $unit"
                # read -r keeps \x20 escapes; apply both properties in one call.
                systemctl --user set-property --runtime "$unit" \
                  "CPUWeight=$weight" "MemoryHigh=$memhigh" || true
              done <<<"$units"
            done
    '';
  };
in {
  boot = {
    kernelParams = [
      # Full preemption for lower wakeup latency (explicit even if switching off zen).
      "preempt=full"

      # Disable lockup watchdogs to avoid periodic per-core interrupts.
      "nowatchdog"
    ];

    # Load ntsync for Wine/Proton NT sync primitives (built-in on zen, module on mainline).
    kernelModules = ["ntsync"];

    kernel.sysctl = {
      # Raise memory-map limit for DX12 games under Proton (matches SteamOS).
      "vm.max_map_count" = 2147483642;

      # Turn off background memory compaction to avoid frame-time spikes.
      "vm.compaction_proactiveness" = 0;
    };
  };

  services = {
    # Grant local seat access to /dev/ntsync, and raise amdgpu power1_cap to firmware max.
    udev.extraRules = ''
      KERNEL=="ntsync", MODE="0660", TAG+="uaccess"

      SUBSYSTEM=="hwmon", ATTR{name}=="amdgpu", PROGRAM="${pkgs.coreutils}/bin/cat %S%p/power1_cap_max", ATTR{power1_cap}="%c"
    '';

    # Run scx_lavd via scx_loader for latency-critical game threads.
    # Stop manually with: systemctl stop scx_loader
    scx-loader = {
      enable = true;
      config.default_sched = "scx_lavd";
    };

    # Spread device interrupts (GPU, NVMe) across cores.
    irqbalance.enable = true;

    pipewire = {
      # Lower PipeWire quantum to 512 frames (~10.6 ms at 48 kHz); 256 causes xruns on the USB headset mic.
      extraConfig.pipewire."92-low-latency" = {
        "context.properties" = {
          "default.clock.quantum" = 512;
          "default.clock.min-quantum" = 512;
          "default.clock.max-quantum" = 2048;
        };
      };

      # Extra ALSA buffer headroom for the wireless USB headset mic (matched by node.name, not card index).
      wireplumber.extraConfig."92-usb-headset-mic" = {
        "monitor.alsa.rules" = [
          {
            matches = [
              {
                "node.name" = "~alsa_input\\.usb-Logitech_PRO_X_Wireless_Gaming_Headset.*";
              }
            ];
            actions.update-props = {
              "api.alsa.headroom" = 1024;
            };
          }
        ];
      };
    };
  };

  # Skip core dump tracing while a game runs via a /run drop-in.
  # Disk size limits outside games live in ./base.nix.
  systemd.services.game-coredump-quiet = {
    description = "Skip core dump stack traces while a game runs";
    # System units need coreutils on PATH for mkdir and rm.
    path = [pkgs.coreutils];
    serviceConfig = {
      Type = "oneshot";
      # Stay active after ExecStart so ExecStop runs on stop.
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "game-coredump-quiet-start" ''
        mkdir -p /run/systemd/coredump.conf.d
        {
          echo '[Coredump]'
          echo 'ProcessSizeMax=0'
        } >/run/systemd/coredump.conf.d/50-game.conf
      '';
      ExecStop = pkgs.writeShellScript "game-coredump-quiet-stop" ''
        rm -f /run/systemd/coredump.conf.d/50-game.conf
      '';
    };
  };

  # Let gamemode group members toggle game-coredump-quiet without a password prompt.
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        action.lookup("unit") == "game-coredump-quiet.service" &&
        subject.isInGroup("gamemode")
      ) {
        return polkit.Result.YES;
      }
    });
  '';

  # GameMode settings (enabled in ../hosts/nixos.nix).
  programs.gamemode.settings = {
    general = {
      # Pin performance governor/EPP while a game runs.
      desiredgov = "performance";
      # Raise game thread priority by 10 nice levels.
      renice = 10;
      # Top best-effort I/O priority for texture and shader reads.
      ioprio = 0;
      inhibit_screensaver = 1;
    };

    # Run background throttling on game start/exit (must finish within gamemode's 10s timeout).
    custom = {
      start = "${lib.getExe gameThrottle} start";
      end = "${lib.getExe gameThrottle} end";
    };
  };

  # Nested Wayland compositor for games.
  # Keep capSysNice off because Steam's bubblewrap sandbox blocks setcap wrappers (NoNewPrivs).
  programs.gamescope = {
    enable = true;
    capSysNice = false;
  };
}
