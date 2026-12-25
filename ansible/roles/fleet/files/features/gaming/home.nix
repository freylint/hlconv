# Gaming: Steam and its tools, plus the standalone RuneScape launchers. This is
# a home-manager module, imported per account.
#
# Steam is per-user here instead of the machine-wide programs.steam, so accounts
# like 'media' do not get it. What cannot be per-user lives in
# ../../systems/base.nix:
#   - hardware.graphics.enable32Bit, which the 32-bit Steam client and most
#     games need.
#   - programs.gamemode. Its daemon needs a setcap wrapper, a polkit action and
#     a system group. ../../systems/tweaks.nix tunes it, and also enables
#     programs.gamescope, which is the copy the `gamescope-game` and
#     `gamescope-compy` wrappers run through their runtimeInputs below.
#   - Controller udev rules, and the firewall holes for Remote Play and
#     local-network transfer, would need programs.steam over there. This module
#     has neither.
{
  # `config` is here for config.home.homeDirectory, which the MangoHud block
  # below writes into its output_folder. Hard-coding /home/gen there would be a
  # second place to keep an account name.
  config,
  lib,
  pkgs,
  ...
}: let
  # Proton-GE, offered as a Steam compatibility tool rather than as a package.
  #
  # proton-ge-bin's default output is a one-line file that refuses the job
  # ("should not be installed into environments"). The tool itself is in its
  # `steamcompattool` output, and Steam has to be told about it through
  # STEAM_EXTRA_COMPAT_TOOLS_PATHS, a list of tool directories separated by
  # colons, which is what makeSearchPathOutput builds. Steam then lists it as
  # "GE-Proton..." under Properties > Compatibility for each game, or as the
  # default under Settings > Compatibility. Nothing switches over on its own.
  # This only offers the choice.
  #
  # We use .override instead of a session variable because `steam` is an
  # FHS-sandbox wrapper, and this is how programs.steam.extraCompatPackages
  # reaches inside it. It also sets the variable however the client starts:
  # from the desktop entry, from a terminal, or from a session that never
  # sourced the Nix profile.
  #
  # Upstream Proton is what Valve ships inside the client, and none of this
  # touches it.
  steam-client = pkgs.steam.override {
    extraEnv.STEAM_EXTRA_COMPAT_TOOLS_PATHS =
      lib.makeSearchPathOutput "steamcompattool" "" [pkgs.proton-ge-bin];
  };

  # Steam on the desktop as an ordinary window, opened on the games list.
  #
  # This is deliberately not `gamemoderun steam`. libgamemodeauto registers
  # whatever process it is loaded into, so preloading here would hold GameMode
  # on for as long as the client is open, idle included. That means the
  # performance governor, raised I/O priority and a blocked screensaver, all
  # day. `gamescope-game` below applies GameMode per game instead, so it is on
  # only while a game runs.
  #
  # The client must not be wrapped in anything either. A nested compositor
  # around it made Steam come up in Big Picture, because Steam detects
  # gamescope and forces gamepadui.
  #
  # So this adds one flag and one default argument.
  #
  # -nofriendsui drops the Friends and Chat UI, which runs as its own
  # steamwebhelper CEF process. Measured here, steamwebhelper holds about
  # 600 MiB across its processes, and on a 16 GiB host that competes with the
  # game for RAM. See ../../systems/tweaks.nix, on the MemoryHigh in its
  # GameMode hook, for what that pressure does to frame times. The trade is
  # real: the friends list and chat are gone from the client, not hidden. We
  # take it because this account runs Discord anyway.
  #
  # The flag was checked against the installed client, not copied from a forum
  # post. The string appears in both ubuntu12_32/steam and
  # ubuntu12_32/steamclient.so. The flags people usually pair it with do not,
  # and they are left out on purpose:
  #   - -nochatui is in no binary the client ships. A dead flag that looks like
  #     it is doing something is worse than no flag.
  #   - -silent does exist, but it starts the client with no window at all,
  #     which is the opposite of what the default argument below wants.
  #
  # Now the default argument. Steam has no setting for which view it opens in.
  # It restores whatever was open when it last exited. But it does act on a
  # steam:// URL given on the command line, even on a cold start, and
  # `open/minigameslist` is the compact games list, which Steam calls "small
  # mode". Passing it every time would break the URL handler and the desktop
  # entry's own actions, so it is only a default: any argument at all, from %U
  # or from a steam:// link, wins instead. The flag is not a default and always
  # goes through.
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

  # A sampler for the host, built to answer "what is stuttering 20 minutes in?".
  #
  # It writes one TSV row per interval for as long as the game runs. That is
  # the only way to tell the likely causes apart, because they all look like
  # stutter and each one moves a different column. Read a run by asking which
  # column climbs when the frame times go bad:
  #
  #   cpu_stall_ms + game_cpu%     the game is CPU-bound and the cores are gone
  #   mem_stall_ms + scope_swap_M  the zram path ../../systems/base.nix explains
  #   vram_G at the card's size    VRAM is full, and amdgpu is pushing into gtt_G
  #   gtt_G climbing               that push, which means textures over PCIe
  #   gpuW at cap / juncC          the GPU's power or heat limit
  #   io_stall_ms + log_lines      something is logging the session to death
  #
  # The stall columns are the honest ones. They are PSI `full` for the game's
  # own cgroup, which means milliseconds in the interval during which EVERY task
  # in it was blocked on that resource. No frame can be drawn during one of
  # those, so this is stutter measured, not guessed at from an average.
  #
  # This is not mangohud's job. That overlay reports the frame times, and
  # `mangohud %command%` turns it on. This says what the machine was doing
  # while those frames happened, which is the half mangohud cannot see.
  #
  # Nothing here needs privilege. It reads sysfs, /proc and the user's own
  # cgroup, and writes nothing outside $XDG_STATE_HOME, so it is safe to leave
  # in a launch option.
  gameSample = pkgs.writeShellApplication {
    name = "game-sample";
    runtimeInputs = [
      pkgs.coreutils
      # For `find`, which reads every cgroup.procs under the game's cgroup.
      pkgs.findutils
      pkgs.gawk
      # For `pgrep`, used on the game's main thread and the desktop's own
      # processes.
      pkgs.procps
      # For `journalctl`. The log_lines column exists because this host once
      # measured 340 gamescope warnings a second going to the journal and to
      # Steam's console-linux.txt, and that write path is not free. It has been
      # measured again since: 734,323 copies of one gamescope xwm warning in 36
      # minutes, which was 96% of every journal entry in that window. The
      # wrapper below now drops that line at the source, so a healthy run reads
      # near zero here.
      #
      # Read this column as a floor, not a count. journald rate-limits, and it
      # logs the fact ("Suppressed 6472 messages from user@1000.service"), so
      # what `journalctl --since` returns is only what got through. The same
      # pair of 2026-12-11 runs emitted 80 and 330 lines a second while this
      # column read 10 and 290. It under-reports, and by a factor that
      # changes.
      pkgs.systemd
    ];
    text = ''
      # The argument is a PID. Its lifetime is the sampling window, and its
      # cgroup is where we read pressure from. The wrapper below passes its own
      # $$, which `exec` turns into gamescope. So sampling starts with the
      # compositor and stops when it does, with no PID file and nothing to
      # clean up. A bare `game-sample` samples until you interrupt it.
      watch=''${1:-}
      interval=''${GAMESCOPE_SAMPLE_INTERVAL:-10}

      # Where to read pressure from.
      #
      # This USED to be the watch pid's own cgroup, on the reasoning that Steam
      # puts the launch options in app-steam-app<appid>-<pid>.scope, so asking a
      # process already inside it is cheaper than going looking. That reasoning
      # is wrong on this host, and the column it broke is every column that
      # comes from a cgroup.
      #
      # Steam launches the options through `steam-runtime-launch-client
      # --alongside-steam`, which runs them in the STEAM CLIENT's scope. The
      # wrapper passes its own $$, exec turns that into gamescope, and gamescope
      # therefore sits in the client's scope too. The title lands in
      # app-steam-app* further down, inside the reaper. Measured on 2026-12-18:
      #
      #   gamescope  -> a launcher scope for the Steam client  0.89G, swap 0.96G
      #   the game   -> app-steam-app1422450-35425.scope       8.26G, swap 2.33G
      #
      # So a 362-row run reported game_cpu% = 0 on every row while the game held
      # 4.5 cores, and scope_swap_M tracked the client's swap, not the game's.
      # Any figure in this file quoted from a stall or scope column predates
      # this fix and describes the Steam client.
      #
      # The fallback below is still that cgroup, because something has to be
      # read before the title exists. game_cg takes over as soon as it does.
      cg_fallback=/sys/fs/cgroup$(
        awk -F: '$1=="0"{print $3}' "/proc/''${watch:-self}/cgroup" 2>/dev/null
      )
      cg=$cg_fallback

      # The scope Steam puts the TITLE in, or empty until it exists.
      #
      # This cannot be settled once at startup: the sampler runs from the
      # wrapper, and the title starts minutes after gamescope does. So the loop
      # asks again on every tick until it finds one.
      #
      # It looks beside the fallback scope, because both are children of the
      # same app.slice. The biggest one wins, so two games running at once give
      # the one actually holding memory rather than whichever sorted first.
      # `''${cg_fallback%/*}` is the parent, by parameter expansion, so this adds
      # no dependency. A glob that matches nothing leaves the literal pattern,
      # which the read test below rejects.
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

      # This matches on the hwmon node's own name, and on the DRM device that
      # really reports VRAM, never on a card index. This host enumerates its
      # only card as card1 today, and ../../systems/tweaks.nix rejects
      # GameMode's GPU optimisations for exactly that assumption.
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

      # Every read below goes through this. A sysfs file can be missing on
      # another host, or disappear mid-run when a GPU enters runtime PM, and
      # `set -u` plus a bare cat would end the whole run over one column.
      g() { cat "$1" 2>/dev/null || echo 0; }

      # PSI. The "full" line is the one where every task in the cgroup was
      # stalled. Its total= is a MICROSECOND counter that only goes up, so what
      # we want is how much it changed over the interval, in ms.
      psi() {
        awk '/^full/{for (i = 1; i <= NF; i++) if ($i ~ /^total=/) {
               sub("total=", "", $i); print $i; exit
             }} END{print 0}' "$1" 2>/dev/null | head -1
      }

      # Fields 14 and 15 of /proc/<pid>/stat are utime and stime in USER_HZ.
      # That is 100 on Linux whatever CONFIG_HZ says, and CONFIG_HZ is 1000
      # here, so the divisor is not this kernel's tick.
      jiffies() { awk '{print $14 + $15}' "/proc/$1/stat" 2>/dev/null || echo 0; }
      # The desktop processes this module's GameMode hook de-weights, added
      # up. When the game stalls, this column says whether anything else was
      # running. The `|| true` is there because pgrep exits 1 when it matches
      # nothing, and under the `set -o pipefail` writeShellApplication applies,
      # that would end the run instead of reporting a zero.
      bg_jiffies() {
        local total=0 p
        for p in $(pgrep -f 'firefox|Discord|steamwebhelper|claude|\bcode\b' 2>/dev/null || true); do
          total=$((total + $(jiffies "$p")))
        done
        echo "$total"
      }

      # Work out which process is the game. Steam, pressure-vessel and Proton
      # all sit between this script and the title. Inside the game's own
      # cgroup, the biggest process is the game, by ten times or more over the
      # reaper, the helpers and xalia.exe. So this asks the cgroup instead of
      # matching on a name, and it needs to know nothing about the engine. Run
      # on its own, where the cgroup is whatever shell started it, it falls
      # back to Source 2's name for its main thread.
      #
      # It reads every cgroup.procs under the cgroup, not just the scope's own.
      # Steam's reaper and pressure-vessel can land the title in a child
      # cgroup, and reading only the top one then finds the helpers and misses
      # the game. Measured: 154 of the 169 rows in the 10:49 2026-12-11 run
      # reported game_cpu% = 0 while gpu% held 65. This function was returning
      # nothing, and the column was dead for the whole session.
      game_pid() {
        local p rss best=0 pid=""
        while read -r p; do
          # A PID can exit between the read and the stat, and a cgroup can
          # list a process this user is not allowed to look at.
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
      # This goes to stderr, which under Steam is console-linux.txt, so a run
      # can be found again from the client's own log.
      echo "game-sample: every ''${interval}s -> $log" >&2

      {
        printf 'ts\telapsed_s\tvram_G\tgtt_G\tgpu%%\tgpuW\tjuncC\tmemC\tcpuC'
        printf '\tavail_M\tzram_M\tscope_G\tscope_swap_M\tgame_cpu%%\tbg_cpu%%'
        printf '\tcpu_stall_ms\tio_stall_ms\tmem_stall_ms\tlog_lines\n'
      } >"$log"

      # We look the game's PID up on every tick until it shows up, and again
      # if it changes, because the title starts minutes after this script does.
      #
      # The result is a percentage of one core, the way `top` reports it. So
      # 600 is six cores, and on this 12-thread host that is every physical
      # core the game can hold. A first sample has nothing to subtract from,
      # which is what the a == 0 case is for.
      #
      # The divisor is the tick we measured, passed in as $3, not $interval. A
      # tick is `sleep $interval` plus the work below it, which is a dozen awk
      # and journalctl runs. At interval=10, the elapsed_s column of the
      # 2026-12-11 runs steps by 13. So dividing by 10 overstated every CPU
      # percentage in this file by about a third.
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
        # How long this tick REALLY took, for cpu_pct's divisor.
        tick=$((SECONDS - last))
        last=$SECONDS
        # Move onto the game's own cgroup the moment Steam makes it. See game_cg
        # above for why the startup guess is the Steam client's scope and not
        # the game's.
        if [ "$cg" = "$cg_fallback" ]; then
          found=$(game_cg)
          if [ -n "$found" ]; then
            cg=$found
            echo "game-sample: reading $cg" >&2
            # PSI totals belong to the cgroup they came from, so the baselines
            # taken against the fallback mean nothing here. Re-read them, which
            # costs this one row its stall figures (they come out as zero)
            # rather than printing a delta between two different cgroups.
            p_cpu=$(psi "$cg/cpu.pressure")
            p_io=$(psi "$cg/io.pressure")
            p_mem=$(psi "$cg/memory.pressure")
            # And look the game up again, because game_pid searches $cg and the
            # answer it gave for the client's scope was the wrong process.
            game=
          fi
        fi

        # This tests `-r /proc/$game/stat`, not `-d /proc/$game`. With $game
        # empty, that second form tests `/proc/`, which is a directory. So the
        # PID got looked up again and the baseline zeroed again on every single
        # tick, and cpu_pct reports 0 for a zero baseline. That is the bug that
        # emptied the game_cpu% column. The condition below cannot pass by
        # accident.
        if [ -z "$game" ] || [ ! -r "/proc/$game/stat" ]; then
          game=$(game_pid)
          if [ -n "$game" ]; then
            # Set the baseline for the new PID right away instead of leaving
            # g_prev at 0, so only this row reports 0 for it, not every row.
            # We also name it on stderr, which is console-linux.txt under
            # Steam, because a column this quiet once failed for a whole
            # session with nobody noticing. Now a run can be checked against
            # what the sampler thought the game was.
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

  # A per-game gamescope wrapper, meant for a game's Steam launch options:
  #
  #   gamescope-game %command%
  #
  # It carries the resolution and refresh-rate tweak for the game, not for the
  # Steam client.
  #
  # gamemoderun runs on the inside (`gamescope -- gamemoderun game`), so the
  # preload lands on the game and not on the compositor.
  #
  # This was checked, because somebody once misread it and changed it to
  # `gamemoderun gamescope`, and the misreading is worth writing down. GameMode
  # does engage from the inside. Measured live during a Deadlock session on
  # 2026-12-11: `gamemoded -s` reported active, scaling_governor read
  # `performance` against `powersave` at idle, so desiredgov applied, gamemoded
  # logged `Executing script [... game-throttle start]`, and the background
  # services were sitting at CPUWeight=20 with MemoryHigh=2.28 GiB.
  # That is the hook's effect, not just the fact that it ran.
  #
  # It works through a process earlier in Steam's chain than the game. The
  # registered client was pid 26733, which was `bash` at registration and
  # `srt-bwrap` after it exec'd, and it was never removed, so GameMode held for
  # the whole session. The 30 `gamemodeauto: dlopen failed - libgamemode.so`
  # lines per session are the innermost attempt failing. gamemoderun exports
  # LD_PRELOAD=libgamemodeauto.so.0 with an LD_LIBRARY_PATH into /nix/store, and
  # pressure-vessel's container does not have that path. That is noise, not a
  # failure, because registration already happened outside the container. The
  # wrapper's stderr filter below drops those lines.
  #
  # Two things do not apply, and cannot from either side: renice and ioprio.
  # gamemoded logs `Refused to renice client [26733]: prio was (-10) but we
  # expected (0)`, and the matching ioprio skip. Steam has already niced that
  # chain to -10, and `ps -o ni` confirms srt-bwrap and steam.exe at -10, which
  # is exactly what `renice = 10` in ../../systems/tweaks.nix was asking for.
  # So nothing is lost. There is nothing left to do.
  #
  # Here is the trap, written down because it cost a wrong conclusion once.
  # gamemoded is a user unit, so its log lines go to user@1000.service, and
  # journald rate-limits that unit. During a session that flooded the journal
  # (see the stderr filter below), journald logged `Suppressed 6472 messages
  # from user@1000.service`, and the `Adding game` and `Executing script` lines
  # were among the ones lost. An empty `journalctl --user -u gamemoded` is not
  # proof that GameMode did not run. Ask `gamemoded -s` and read
  # scaling_governor instead.
  #
  # This is also the only thing that turns GameMode on. A game launched without
  # these launch options gets neither gamescope nor GameMode.
  #
  # One builder, two wrappers, and both are in home.packages below:
  #
  #   gamescope-game    output mode taken from the monitor as it is right now
  #   gamescope-compy   the same wrapper, pinned to 1280x720
  #
  # `fixedMode` is the only difference between them. Everything else, flags
  # included, is shared by build rather than copied, so a change here lands in
  # both. A fixed mode is for a game that cannot hold the panel's native
  # resolution. gamescope renders it at 1280x720 and scales that up to the
  # display. That is the same trick as GAMESCOPE_RENDER_PERCENT below, except
  # the game is told about the mode, which matters for games that pick their own
  # resolution from the one they are handed.
  mkGamescopeWrapper = {
    name,
    fixedMode ? null,
  }: let
    # No pinned mode is written as 0x0 here, and the script reads that as
    # "whatever the monitor is in". One attrset, instead of a branch per
    # dimension.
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
        # For `grep`, used by the stderr filter at the bottom of this
        # script.
        pkgs.gnugrep
        # Plain gamescope, not the CAP_SYS_NICE wrapper in /run/wrappers/bin.
        # Steam runs launch options inside its bubblewrap FHS sandbox, where
        # PR_SET_NO_NEW_PRIVS makes that wrapper exit 1 before gamescope ever
        # starts. ../../systems/tweaks.nix sets capSysNice = false for the same
        # reason, and that is also what makes this package reachable.
        pkgs.gamescope
        # For `mangohud`, the overlay GAMESCOPE_HUD turns on below.
        pkgs.mangohud
        # For `cosmic-randr`, which reads COSMIC's live output state.
        pkgs.cosmic-randr
        # For `awk`, which picks the current mode out of its listing.
        pkgs.gawk
      ];
      text = ''
        # No --steam here, on purpose. That flag puts gamescope's window
        # manager into Steam-session mode, where it waits for the Steam
        # client's own windows before it will show anything. With only a game
        # inside, gamescope runs along happily and never maps a window at all.
        # You can hear the game and it is clearly alive, and the screen keeps
        # showing the desktop. The flag was right when gamescope hosted the
        # client. It is wrong now that it hosts one game. The in-game overlay
        # does not need it, because Steam injects gameoverlayrenderer.so into
        # the game either way.
        #
        # --expose-wayland lets a native Wayland game talk Wayland to gamescope
        # instead of going through Xwayland.
        args=(--fullscreen --expose-wayland)

        # The pinned mode, or 0 for "whatever the monitor is in". It is always
        # written out, so the two wrappers differ in these two numbers and in
        # nothing else.
        fixed_width=${toString pinned.width}
        fixed_height=${toString pinned.height}

        # Match the monitor as it is right now, instead of writing a mode
        # down here, so a mode changed at runtime is picked up at the next
        # launch with no rebuild.
        #
        # This asks cosmic-randr, which talks to COSMIC's output management.
        # `list --kdl` prints each output with a `mode` line per mode, and the
        # live one carries `current=#true`. The line is `mode <w> <h> <rate>`.
        #
        # It takes the FIRST current mode it finds. cosmic-randr has no notion
        # of focus, and this host has one monitor, so that is the right one.
        # On a second monitor this would pick by listing order rather than by
        # where the game opens.
        #
        # The rate is in millihertz, and gamescope takes whole frames per
        # second, so it is divided by 1000 and rounded. A value under 1000 is
        # taken to be in Hz already.
        #
        # NOT YET SEEN WORKING. The awk below is written from the shape of
        # cosmic-randr's KDL, and this host has not logged into the COSMIC
        # session to check it against real output. The branch is non-fatal
        # either way: with no mode, gamescope sizes itself to the display it
        # opens on, and the `else` says so on stderr.
        #
        # A pinned wrapper still asks. The refresh rate it reads is the panel's,
        # and capping frames to it is right whatever the resolution is.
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
          # This is not fatal. With no mode, gamescope sizes itself to the
          # display it opens on. It is still worth saying out loud, because the
          # refresh cap is the whole point of the branch above.
          echo "${name}: could not read the active output; letting gamescope choose" >&2
        fi

        # The pin beats the live mode, and it applies even when the query
        # above failed. It is not a guess about the display, so a pinned
        # wrapper still gets its resolution even then.
        if [ "$fixed_width" != 0 ]; then
          width=$fixed_width
          height=$fixed_height
        fi

        # These are separate conditions because the two halves can now come
        # from different places: a pinned resolution with the panel's refresh
        # rate, or a pinned resolution and no refresh rate at all.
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

        # An optional internal render resolution, as a whole percentage of
        # the output mode, set per game in its launch options:
        #
        #   GAMESCOPE_RENDER_PERCENT=80 gamescope-game %command%
        #
        # gamescope renders the game at that size and scales it up to the output
        # with FSR 1.0. That is the one lever with a big, controllable effect in
        # a GPU-bound game: 80 is 64% of the pixels of 1920x1080, and 67 is 44%.
        # It does nothing for a CPU-bound game, which at 1080p is most of what
        # this host plays, so it is opt-in per game rather than on by default.
        # Leaving it unset, or setting 100, leaves the argument list exactly as
        # it was.
        #
        # It is a whole percent, not a 0.8-style scale, because $(( )) has no
        # decimals.
        pct=''${GAMESCOPE_RENDER_PERCENT:-100}
        if [ "$pct" != 100 ] && [ -n "''${width:-}" ]; then
          # Rounded down to an even number, because FSR prefers even
          # dimensions.
          rw=$(( (width * pct / 100) / 2 * 2 ))
          rh=$(( (height * pct / 100) / 2 * 2 ))
          args+=(-w "$rw" -h "$rh" -F fsr --sharpness 5)
          echo "${name}: rendering ''${rw}x''${rh} -> FSR -> ''${width}x''${height}" >&2
        fi

        # The frame-timing overlay, for a game running under this wrapper:
        #
        #   GAMESCOPE_HUD=1 gamescope-game %command%
        #
        # This used to add gamescope's own --mangoapp. It does not any more. On
        # this host mangoapp cannot open the nested X display, so it dies the
        # moment it starts and gamescope starts it again for as long as the
        # game runs. Measured during a Deadlock session on 2026-12-18: 5,647
        # crashes in 40 minutes, about 2.4 a second. Each one wrote a 1.6 MB
        # core dump and about 1,496 lines to the journal. That cost 51% of one
        # core the whole session and left 4.1 GB in
        # /var/lib/systemd/coredump. The overlay never drew a frame.
        #
        # So the variable now says where the overlay went instead of turning a
        # broken one on. Ignoring it in silence would be worse: the symptom was
        # a session with no overlay and no reason given.
        #
        # So the variable now runs mangohud instead. It goes on the INSIDE, next
        # to the game and after gamemoderun, because it is a Vulkan layer that
        # has to load into the game's own process. Nothing fights it for the
        # overlay now that --mangoapp is gone, which was the old reason not to
        # pair the two.
        #
        # NOT yet seen drawing on screen. The wrapper builds and `mangohud`
        # resolves on its PATH, and that is all that has been checked. It is
        # here because the host it is meant to debug has no overlay at all
        # right now.
        #
        # This is an `if` rather than `[ -n ... ] && ...`. That short form is
        # safe where it sits today, but under the `set -e`
        # writeShellApplication applies, it kills the script if it is ever the
        # last command or gets moved into a function. Two lines avoid that
        # edge.
        hud=()
        if [ -n "''${GAMESCOPE_HUD:-}" ]; then
          hud=(mangohud)
          echo "${name}: overlay on, through mangohud" >&2
        fi

        # Sample the host for as long as the session runs, into a TSV:
        #
        #   GAMESCOPE_SAMPLE=1 gamescope-game %command%
        #
        # See `gameSample` above for what the columns are for. The value is the
        # interval in seconds, so =1 is a row a second and =30 is a row every
        # half minute. Anything that is not a number gets the 10 s default.
        #
        # It is put in the background BEFORE the exec, and handed $$, which is
        # the PID `exec` turns into gamescope. So the sampler outlives this
        # shell, samples the cgroup the game is in, and exits when the
        # compositor does. It is deliberately not exec'd last and not wrapped
        # around the game, because nothing should sit between gamescope and the
        # title it is hosting.
        if [ -n "''${GAMESCOPE_SAMPLE:-}" ]; then
          case $GAMESCOPE_SAMPLE in
            "" | *[!0-9]*) GAMESCOPE_SAMPLE_INTERVAL=10 ;;
            *) GAMESCOPE_SAMPLE_INTERVAL=$GAMESCOPE_SAMPLE ;;
          esac
          export GAMESCOPE_SAMPLE_INTERVAL
          ${lib.getExe gameSample} "$$" &
        fi

        # Harmless stderr lines we already know about, dropped before anything
        # writes them down.
        #
        # gamescope 3.16.23 has no log-level flag, and `--help` lists none, so
        # the only place to filter is here. Here is the right place anyway,
        # because Steam's srt-logger reads this stderr and writes it BOTH to the
        # journal and to ~/.local/share/Steam/logs/console-linux.txt. One
        # filter, two destinations.
        #
        # Measured in the 10:49 2026-12-11 session, over 36 minutes:
        #
        #   734323  xwm: got the same buffer committed twice, ignoring.
        #     2910  ld.so: gameoverlayrenderer.so ... wrong ELF class
        #       30  gamemodeauto: dlopen failed
        #
        # That was 96% of every journal entry on the machine in that window.
        # systemd-journald spent 25.8 s of CPU on it, and journald's own rate
        # limiter dropped thousands more ("Suppressed 6472 messages").
        #
        # The -F and the full-substring patterns are on purpose. This drops
        # three known lines and nothing else. gamescope's other warnings, and
        # anything Proton or the game says, still get through. That includes
        # `xdg_backend: Compositor released us but we were not acquired`, which
        # is rare, 96 times in that session, is a real presentation fault, and
        # is exactly what a loose pattern here would hide.
        #
        # This uses `exec 2> >(...)` and not a pipeline. A pipeline would make
        # this shell wait, and this shell has to `exec` into gamescope so the
        # PID handed to the sampler above is the compositor's. The grep starts
        # before the redirect takes effect, so its own stderr is the original
        # one, and it exits on EOF when gamescope does.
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

  # The same wrapper at 1280x720, for a game that runs better, or only runs
  # right, below the panel's native mode.
  gamescope-compy = mkGamescopeWrapper {
    name = "gamescope-compy";
    fixedMode = {
      width = 1280;
      height = 720;
    };
  };

  # Steam's own desktop entry, with one line pointed somewhere else. Writing
  # the file from scratch would mean copying nine actions and about thirty
  # translations of each, so only the Exec line is patched. The actions, like
  # Store, Library and Big Picture, keep calling plain `steam` on purpose.
  # They hand work to a client that is already running. They do not start new
  # sessions.
  #
  # It lands in $XDG_DATA_HOME, which comes before the profile in
  # XDG_DATA_DIRS. So it hides the package's copy under the same steam.desktop
  # ID, instead of showing up next to it in the launcher.
  steam-desktop-entry = pkgs.runCommand "steam-tweaked-desktop-entry" {} ''
    install -Dm644 ${steam-client}/share/applications/steam.desktop \
      "$out/steam.desktop"
    substituteInPlace "$out/steam.desktop" \
      --replace-fail "Exec=steam %U" "Exec=${lib.getExe steam-tweaked} %U"
  '';
in {
  home.packages = with pkgs; [
    # Unfree. allowUnfree is set in ../../systems/base.nix. This is the
    # FHS-sandbox wrapper, which is what lets the Steam runtime and the games
    # it downloads run on a system with no FHS. The override above puts
    # Proton-GE within its reach. Writing `steam` here would give the plain
    # client instead.
    steam-client

    # The same sandbox on its own: `steam-run ./some-prebuilt-binary`.
    steam-run

    # The frame-timing and temperature overlay. Set a game's Steam launch
    # options to `mangohud %command%`.
    #
    # Under `gamescope-game` or `gamescope-compy`, use GAMESCOPE_HUD=1 instead
    # and the wrapper runs this for you. gamescope's own --mangoapp is no
    # longer passed, because mangoapp crash-loops on this host. See the
    # GAMESCOPE_HUD comment in `mkGamescopeWrapper` for the measurement.
    #
    # It stays in home.packages as well as the wrappers' runtimeInputs, so a
    # game that is not under a wrapper can still have it.
    mangohud

    # The mod manager for Deadlock. It edits that game's files inside the
    # Steam library, so `steam` above has to have installed the game first.
    # The store path the manager lives in is read-only. The library is not.
    #
    # This is nixpkgs' package, straight from the pin in ../../flake.lock.
    #
    # It used to be a local build. An overlay at `pkg/overlay.nix`, under the
    # flake root, replaced this name with a build of a git submodule vendored
    # at `pkg/deadlock-mod-manager`, because nixpkgs' copy lags a project that
    # has to follow the game patch by patch. That whole arrangement is gone,
    # and here is the trade it leaves behind, said plainly:
    #
    #   - nixpkgs ships 1.0.0. The local build reported `version = "nightly"`.
    #     So this is older, and a mod manager that does not know the game's
    #     current file layout can do nothing useful.
    #   - what it buys: no 201 MB checkout in the tree, no 10-to-20-minute Rust
    #     and pnpm compile on a submodule bump, and no `?submodules=1` on every
    #     flakeref in this repo.
    #   - the local build's pin was not an upstream revision. It was a commit
    #     made here, `e5b0545 "Vendored deadlock-mod-manager at the fleet's
    #     last-known-good pin"`, so "nightly" named no release anyone else can
    #     fetch or check.
    #
    # To go back to a newer one, the honest route is nixpkgs: bump the flake's
    # nixpkgs input, or add an overlay that builds a named upstream tag with
    # `fetchFromGitHub`, which pins a revision upstream actually has.
    deadlock-mod-manager

    # Old School RuneScape, which has nothing to do with Steam. Both of these
    # are standalone launchers that download and run the game themselves.
    #
    # bolt-launcher is what nixpkgs offers in place of a Jagex Launcher. There
    # is no `jagexlauncher` attribute on this channel, because the official
    # launcher is a Windows .NET app with no Linux build. The one package that
    # used to cover this, `runescape`, is now an alias that throws, and its
    # message is the whole argument for the swap:
    #
    #   'runescape' was removed due to a lack of maintenance, insecure
    #   dependencies, and incompatibility with Jagex accounts. Please consider
    #   using 'bolt-launcher' instead.
    #
    # Bolt does the Jagex-account OAuth login in a built-in CEF browser and
    # hands the per-character credentials it gets back to the client it
    # launches. That is the part a plain client cannot do for itself.
    #
    # This is built for OSRS, which means RuneLite and HDOS. RS3's NXT client
    # sits behind the package's own `enableRS3` flag, which only adds gtk2-x11
    # and OpenSSL 1.1 to its FHS environment. It is left off because nothing
    # here plays RS3 and the flag drags in an OpenSSL that is past end of life.
    # Turn it on with an override here if that changes.
    bolt-launcher

    # The RuneLite launcher on its own, for an old-style login that is not a
    # Jagex account. Bolt does not run this package when it launches RuneLite.
    # It fetches its own copy of the client. So the two share a config
    # directory and not a store path. And a Jagex account needs the credentials
    # Bolt passes in, so for those, start from Bolt rather than from this
    # desktop entry.
    #
    # This is the `launcher` repo, not the client. It fetches and runs the
    # current RuneLite client jar at startup, so the client updates itself
    # between rebuilds, and the flake pins only the launcher.
    runelite

    # `steam-tweaked` goes on PATH too, so the client starts the same way from
    # a terminal as it does from the desktop entry.
    steam-tweaked

    # These go on PATH because Steam looks launch options up there:
    # `gamescope-game %command%`, or `gamescope-compy %command%` for the
    # 1280x720 copy of the same wrapper.
    gamescope-game
    gamescope-compy

    # On PATH so a session can be sampled with no game running, which gives a
    # baseline to compare a stuttering run against. Run `game-sample` until you
    # interrupt it, or `GAMESCOPE_SAMPLE=10 gamescope-game %command%` from
    # Steam.
    gameSample
  ];

  xdg.dataFile."applications/steam.desktop".source = "${steam-desktop-entry}/steam.desktop";

  # MangoHud's own config, which is what makes it WRITE a frame log and not
  # just draw one.
  #
  # This was a hand-written file in ~/.config for a day, which is the reason it
  # is here now: the thing that finally measured the hitching on 2026-12-18 was
  # sitting outside the flake, where a reinstall loses it and nobody reading
  # this tree would know it existed.
  #
  # What each line is for:
  #   output_folder   where the CSV lands. The files are named after the GAME,
  #                   as deadlock_<date>_<time>.csv, NOT after mangohud. A full
  #                   day was lost looking for ~/MangoHud*.csv, which never
  #                   matches anything.
  #   log_interval=0  a row per frame rather than a sampled average. The point
  #                   is the tail, and an average hides exactly that.
  #   autostart_log=5 start logging 5 s after the game does, with no keypress.
  #                   A log that needs a key bind is a log nobody has when the
  #                   stutter happens.
  #   log_duration=0  no cut-off. A 780-minute session logged 3,020,839 frames
  #                   under this, so 0 really is unlimited here.
  #   frame_timing=1  the per-frame times themselves, which is the only column
  #                   that separated a pacing problem from a throughput one.
  #
  # It also writes a _summary.csv per run, which is where the 1% and 0.1% low
  # figures come from. Those are the numbers to read first.
  #
  # The cost is disk: about 23 MB per 40 minutes of play, in $HOME. Worth it
  # while this host still stutters. When it stops, this block is the thing to
  # delete, and the sampler in ./home.nix is the one to keep.
  xdg.configFile."MangoHud/MangoHud.conf".text = ''
    output_folder=${config.home.homeDirectory}
    log_interval=0
    autostart_log=5
    log_duration=0
    frame_timing=1
    fps
    frametime
  '';

  # The ceiling on Mesa's on-disk pipeline cache, raised from the 1 GiB
  # default.
  #
  # Somebody asked for this, and no measurement has earned it yet. Saying so
  # plainly, because this is where the comment it replaces said to wait. The
  # test that comment named still has not fired. ~/.cache/mesa_shader_cache is
  # 18 MiB, measured again on 2026-12-18 and unchanged since this comment was
  # last written. That is 1.8% of the 1 GiB default and 0.05% of the ceiling
  # below. So nothing is being thrown out and nothing recompiles for want of
  # room. Raising a ceiling nobody is reaching changes nothing today. It is
  # here as headroom for when it is reached, not as a fix for anything anyone
  # has seen.
  #
  # Here is what the symptom would look like, kept because it is specific
  # enough to be mistaken for something else: stutter in an area you have
  # already played, happening again on every launch, and getting worse rather
  # than better with MESA_SHADER_CACHE_DISABLE=1. That last part proves the
  # cache is being read but not kept.
  #
  # 32G, against 641 GiB free on /, where ~/.cache lives. Do not confuse this
  # with Steam's own fossilize cache, in
  # ~/.local/share/Steam/steamapps/shadercache, 9.9 GiB here. This variable
  # does not control that one, and Steam manages it per game.
  #
  # This uses systemd.user.sessionVariables, not home.sessionVariables, which
  # is what the comment it replaces told us to use. That one would have done
  # nothing on this host. The two are not interchangeable here:
  #
  #   - home.sessionVariables only lands in hm-session-vars.sh, which
  #     ~/.profile sources. A greeter starts the session without sourcing it.
  #     __HM_SESS_VARS_SOURCED was missing from the old session's own
  #     /proc/<pid>/environ, while __NIXOS_SET_ENVIRONMENT_DONE, the system
  #     half that comes from /etc/profile, was there. Measured, and that is why
  #     this line is not the one the old comment named.
  #   - systemd.user.sessionVariables lands in
  #     ~/.config/environment.d/10-home-manager.conf, which the systemd user
  #     manager reads. Every app this desktop launches is a scope under
  #     user@1000.service, so the game picks it up.
  #
  # Check it with `systemctl --user show-environment | grep MESA` after a fresh
  # login. That is the check, not the absence of a build error, because a value
  # nothing reads fails quietly.
  systemd.user.sessionVariables.MESA_SHADER_CACHE_MAX_SIZE = "32G";
}
