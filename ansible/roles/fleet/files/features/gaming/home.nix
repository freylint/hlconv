# Gaming: Steam, Proton-GE, gamescope wrappers, and RuneScape launchers.
# System-wide options (32-bit graphics, gamemode, gamescope) live in
# ../../systems/base.nix and ../../systems/tweaks.nix.
{
  # Needed for config.home.homeDirectory in MangoHud.conf below.
  config,
  lib,
  pkgs,
  ...
}: let
  # Expose Proton-GE to Steam via STEAM_EXTRA_COMPAT_TOOLS_PATHS (inside its FHS sandbox).
  steam-client = pkgs.steam.override {
    extraEnv.STEAM_EXTRA_COMPAT_TOOLS_PATHS =
      lib.makeSearchPathOutput "steamcompattool" "" [pkgs.proton-ge-bin];
  };

  # Launch Steam without Friends/Chat UI (-nofriendsui) and default to small mode
  # when no steam:// URL or argument is passed.
  # Do not wrap the client in gamescope or gamemoderun (forces Big Picture / idle boost).
  steam-tweaked = pkgs.writeShellApplication {
    name = "steam-tweaked";
    runtimeInputs = [steam-client];
    text = ''
      if [ "$#" -eq 0 ]; then
        set -- steam://open/minigameslist
      fi
      exec steam -nofriendsui "$@"
    '';
  };

  # Sample GPU, CPU, memory, swap, and PSI stall metrics to a TSV during gameplay.
  # Outputs to $XDG_STATE_HOME/game-sample/<timestamp>.tsv.
  gameSample = pkgs.writeShellApplication {
    name = "game-sample";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gawk
      pkgs.procps
      pkgs.systemd
    ];
    text = ''
      # Optional watch PID ($1); wrapper passes $$ (gamescope) so sampling stops on exit.
      watch=''${1:-}
      interval=''${GAMESCOPE_SAMPLE_INTERVAL:-10}

      # Start with the launch wrapper's cgroup, then switch to app-steam-app* once spawned.
      cg_fallback=/sys/fs/cgroup$(
        awk -F: '$1=="0"{print $3}' "/proc/''${watch:-self}/cgroup" 2>/dev/null
      )
      cg=$cg_fallback

      # Pick the largest app-steam-app*.scope under the parent slice.
      game_cg() {
        local dir best=0 pick="" cur
        for dir in "''${cg_fallback%/*}"/app-steam-app*.scope; do
          [ -r "$dir/memory.current" ] || continue
          cur=$(g "$dir/memory.current")
          if [ "''${cur:-0}" -gt "$best" ]; then
            best=$cur
            pick=$dir
          fi
        done
        printf '%s\n' "$pick"
      }

      # Discover GPU DRM device and hwmon nodes by capability, not card index.
      gpu=
      for d in /sys/class/drm/card*/device; do
        [ -f "$d/mem_info_vram_total" ] || continue
        gpu=$d
        break
      done
      amd=""
      k10=""
      for h in /sys/class/hwmon/hwmon*; do
        case "$(cat "$h/name" 2>/dev/null)" in
          amdgpu) amd=$h ;;
          k10temp) k10=$h ;;
        esac
      done

      # Return 0 if a sysfs file is missing or unavailable during runtime PM.
      g() { cat "$1" 2>/dev/null || echo 0; }

      # PSI `full` total= counter in microseconds.
      psi() {
        awk '/^full/{for (i = 1; i <= NF; i++) if ($i ~ /^total=/) {
               sub("total=", "", $i); print $i; exit
             }} END{print 0}' "$1" 2>/dev/null | head -1
      }

      # Fields 14+15 (utime+stime) in USER_HZ (always 100 on Linux).
      jiffies() { awk '{print $14 + $15}' "/proc/$1/stat" 2>/dev/null || echo 0; }
      # `|| true` prevents pgrep exit 1 (no matches) from tripping pipefail.
      bg_jiffies() {
        local total=0 p
        for p in $(pgrep -f 'firefox|Discord|steamwebhelper|claude|\bcode\b' 2>/dev/null || true); do
          total=$((total + $(jiffies "$p")))
        done
        echo "$total"
      }

      # Pick the largest RSS process across child cgroups (falls back to MainThrd).
      game_pid() {
        local p rss best=0 pid=""
        while read -r p; do
          # Process may exit or belong to another user between reads.
          [ -r "/proc/$p/statm" ] || continue
          rss=$(awk '{print $2}' "/proc/$p/statm" 2>/dev/null || echo 0)
          if [ "''${rss:-0}" -gt "$best" ]; then
            best=$rss
            pid=$p
          fi
        done < <(find "$cg" -name cgroup.procs -exec cat {} + 2>/dev/null || true)
        [ -n "$pid" ] || pid=$(pgrep -x MainThrd | head -1 || true)
        echo "$pid"
      }

      out=''${XDG_STATE_HOME:-$HOME/.local/state}/game-sample
      mkdir -p "$out"
      log=$out/$(date +%Y%m%d-%H%M%S).tsv
      # Print log path to stderr so Steam saves it in console-linux.txt.
      echo "game-sample: every ''${interval}s -> $log" >&2

      {
        printf 'ts\telapsed_s\tvram_G\tgtt_G\tgpu%%\tgpuW\tjuncC\tmemC\tcpuC'
        printf '\tavail_M\tzram_M\tscope_G\tscope_swap_M\tgame_cpu%%\tbg_cpu%%'
        printf '\tcpu_stall_ms\tio_stall_ms\tmem_stall_ms\tlog_lines\n'
      } >"$log"

      # CPU% across one core (100 = 1 full core), divided by actual tick seconds.
      cpu_pct() {
        awk -v a="$1" -v b="$2" -v s="$3" \
          'BEGIN{if (s <= 0) s = 1; d = (b - a); if (d < 0 || a == 0) d = 0;
                 printf "%.0f", d * 100 / (100 * s)}'
      }
      gib() { awk -v v="$(g "$1")" 'BEGIN{printf "%.2f", v / 1073741824}'; }
      mib() { awk -v v="$(g "$1")" 'BEGIN{printf "%.0f", v / 1048576}'; }
      ms() { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.0f", (b - a) / 1000}'; }

      game=
      start=$SECONDS
      last=$SECONDS
      p_cpu=$(psi "$cg/cpu.pressure")
      p_io=$(psi "$cg/io.pressure")
      p_mem=$(psi "$cg/memory.pressure")
      g_prev=0 bg_prev=$(bg_jiffies)
      while [ -z "$watch" ] || kill -0 "$watch" 2>/dev/null; do
        sleep "$interval"
        # Actual elapsed seconds for cpu_pct.
        tick=$((SECONDS - last))
        last=$SECONDS
        # Switch to the game's cgroup once Steam creates app-steam-app*.scope.
        if [ "$cg" = "$cg_fallback" ]; then
          found=$(game_cg)
          if [ -n "$found" ]; then
            cg=$found
            echo "game-sample: reading $cg" >&2
            # Reset PSI baselines and game PID when switching cgroups.
            p_cpu=$(psi "$cg/cpu.pressure")
            p_io=$(psi "$cg/io.pressure")
            p_mem=$(psi "$cg/memory.pressure")
            game=
          fi
        fi

        # Use `-r /proc/$game/stat` (not `-d /proc/$game`) so empty $game does not match /proc/.
        if [ -z "$game" ] || [ ! -r "/proc/$game/stat" ]; then
          game=$(game_pid)
          if [ -n "$game" ]; then
            # Initialize g_prev immediately so only the first row after discovery is 0.
            g_prev=$(jiffies "$game")
            echo "game-sample: game pid $game" \
              "($(cat "/proc/$game/comm" 2>/dev/null || echo unknown))" >&2
          else
            g_prev=0
          fi
        fi
        c=$(psi "$cg/cpu.pressure")
        i=$(psi "$cg/io.pressure")
        m=$(psi "$cg/memory.pressure")
        g_now=$([ -n "$game" ] && jiffies "$game" || echo 0)
        bg_now=$(bg_jiffies)
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
          "$(date +%H:%M:%S)" \
          "$((SECONDS - start))" \
          "$(gib "$gpu/mem_info_vram_used")" \
          "$(gib "$gpu/mem_info_gtt_used")" \
          "$(g "$gpu/gpu_busy_percent")" \
          "$(($(g "$amd/power1_average") / 1000000))" \
          "$(($(g "$amd/temp2_input") / 1000))" \
          "$(($(g "$amd/temp3_input") / 1000))" \
          "$(($(g "$k10/temp1_input") / 1000))" \
          "$(awk '/MemAvailable/{print int($2 / 1024)}' /proc/meminfo)" \
          "$(awk '/^\/dev\/zram0/{print int($4 / 1024)}' /proc/swaps)" \
          "$(gib "$cg/memory.current")" \
          "$(mib "$cg/memory.swap.current")" \
          "$(cpu_pct "$g_prev" "$g_now" "$tick")" \
          "$(cpu_pct "$bg_prev" "$bg_now" "$tick")" \
          "$(ms "$p_cpu" "$c")" \
          "$(ms "$p_io" "$i")" \
          "$(ms "$p_mem" "$m")" \
          "$(journalctl --since "-''${interval}s" --no-pager 2>/dev/null | wc -l)" \
          >>"$log"

        p_cpu=$c p_io=$i p_mem=$m g_prev=$g_now bg_prev=$bg_now
      done
    '';
  };

  # Per-game gamescope + gamemoderun wrapper for Steam launch options:
  #   gamescope-game %command%
  #   gamescope-compy %command%   (fixed 1280x720 output)
  # gamemoderun runs inside gamescope so it tracks the game, not the compositor.
  mkGamescopeWrapper = {
    name,
    fixedMode ? null,
  }: let
    # 0x0 means auto-detect from the active display.
    pinned =
      if fixedMode == null
      then {
        width = 0;
        height = 0;
      }
      else fixedMode;
  in
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [
        pkgs.gamemode
        pkgs.gnugrep
        # Plain gamescope; Steam's bubblewrap sandbox blocks setcap wrappers.
        pkgs.gamescope
        pkgs.mangohud
        pkgs.cosmic-randr
        pkgs.gawk
      ];
      text = ''
        # Omit --steam so gamescope maps the game window without waiting for Steam UI.
        args=(--fullscreen --expose-wayland)

        # Pinned resolution (0 means use the monitor's current mode).
        fixed_width=${toString pinned.width}
        fixed_height=${toString pinned.height}

        # Read the current output mode and refresh rate (mHz -> Hz) from cosmic-randr.
        if mode=$(
          cosmic-randr list --kdl 2>/dev/null |
            awk '
              $1 == "mode" && /current=#true/ {
                rate = $4 >= 1000 ? $4 / 1000 : $4
                printf "%d %d %d\n", $2, $3, rate + 0.5
                exit
              }
            '
        ) && [ -n "$mode" ]; then
          read -r width height refresh <<<"$mode"
        else
          # Non-fatal: gamescope falls back to the display's size.
          echo "${name}: could not read the active output; letting gamescope choose" >&2
        fi

        # Pinned resolution overrides detected output mode.
        if [ "$fixed_width" != 0 ]; then
          width=$fixed_width
          height=$fixed_height
        fi

        if [ -n "''${width:-}" ]; then
          args+=(
            --output-width "$width"
            --output-height "$height"
          )
          echo "${name}: ''${width}x''${height} at ''${refresh:-unknown} Hz" >&2
        fi
        if [ -n "''${refresh:-}" ]; then
          args+=(--nested-refresh "$refresh")
        fi

        # Optional FSR 1.0 render scale percentage, e.g. GAMESCOPE_RENDER_PERCENT=80.
        pct=''${GAMESCOPE_RENDER_PERCENT:-100}
        if [ "$pct" != 100 ] && [ -n "''${width:-}" ]; then
          # Round down to even dimensions for FSR.
          rw=$(( (width * pct / 100) / 2 * 2 ))
          rh=$(( (height * pct / 100) / 2 * 2 ))
          args+=(-w "$rw" -h "$rh" -F fsr --sharpness 5)
          echo "${name}: rendering ''${rw}x''${rh} -> FSR -> ''${width}x''${height}" >&2
        fi

        # Optional MangoHud overlay (GAMESCOPE_HUD=1). Uses mangohud inside
        # gamescope instead of --mangoapp (which crash-loops on this host).
        hud=()
        if [ -n "''${GAMESCOPE_HUD:-}" ]; then
          hud=(mangohud)
          echo "${name}: overlay on, through mangohud" >&2
        fi

        # Optional host sampler (GAMESCOPE_SAMPLE=10 for 10s interval).
        # Backgrounded before `exec` with $$ so it tracks gamescope's lifetime.
        if [ -n "''${GAMESCOPE_SAMPLE:-}" ]; then
          case $GAMESCOPE_SAMPLE in
            "" | *[!0-9]*) GAMESCOPE_SAMPLE_INTERVAL=10 ;;
            *) GAMESCOPE_SAMPLE_INTERVAL=$GAMESCOPE_SAMPLE ;;
          esac
          export GAMESCOPE_SAMPLE_INTERVAL
          ${lib.getExe gameSample} "$$" &
        fi

        # Filter known high-volume stderr noise without blocking `exec gamescope`.
        exec 2> >(
          grep -F --line-buffered -v \
            -e 'xwm: got the same buffer committed twice' \
            -e 'gameoverlayrenderer.so' \
            -e 'gamemodeauto: dlopen failed' >&2
        )

        exec gamescope "''${args[@]}" -- gamemoderun ''${hud[@]+"''${hud[@]}"} "$@"
      '';
    };

  gamescope-game = mkGamescopeWrapper {name = "gamescope-game";};

  # Fixed 1280x720 gamescope wrapper.
  gamescope-compy = mkGamescopeWrapper {
    name = "gamescope-compy";
    fixedMode = {
      width = 1280;
      height = 720;
    };
  };

  # Override steam.desktop Exec line in $XDG_DATA_HOME to use steam-tweaked.
  steam-desktop-entry = pkgs.runCommand "steam-tweaked-desktop-entry" {} ''
    install -Dm644 ${steam-client}/share/applications/steam.desktop \
      "$out/steam.desktop"
    substituteInPlace "$out/steam.desktop" \
      --replace-fail "Exec=steam %U" "Exec=${lib.getExe steam-tweaked} %U"
  '';
in {
  home.packages = with pkgs; [
    # Unfree (allowUnfree in ../../systems/base.nix); wrapped with Proton-GE.
    steam-client

    # The same sandbox on its own: `steam-run ./some-prebuilt-binary`.
    steam-run

    # Frame-timing overlay (`mangohud %command%`, or GAMESCOPE_HUD=1 under gamescope).
    mangohud

    # Deadlock mod manager (nixpkgs pin; modifies game files in Steam library).
    deadlock-mod-manager

    # OSRS Jagex-account launcher (handles OAuth login; enableRS3 left off to skip OpenSSL 1.1).
    bolt-launcher

    # Standalone RuneLite launcher for non-Jagex accounts.
    runelite

    # Same wrapped Steam client on PATH.
    steam-tweaked

    # Steam launch option wrappers (`gamescope-game %command%`, `gamescope-compy %command%`).
    gamescope-game
    gamescope-compy

    # Standalone host sampler (`game-sample`, or `GAMESCOPE_SAMPLE=10 gamescope-game %command%`).
    gameSample
  ];

  xdg.dataFile."applications/steam.desktop".source = "${steam-desktop-entry}/steam.desktop";

  # MangoHud config: auto-log per-frame CSVs into $HOME 5s after launch.
  xdg.configFile."MangoHud/MangoHud.conf".text = ''
    output_folder=${config.home.homeDirectory}
    log_interval=0
    autostart_log=5
    log_duration=0
    frame_timing=1
    fps
    frametime
  '';

  # Raise Mesa's shader cache limit from 1 GiB to 32 GiB.
  # Uses systemd.user.sessionVariables so graphical apps inherit it.
  systemd.user.sessionVariables.MESA_SHADER_CACHE_MAX_SIZE = "32G";
}
