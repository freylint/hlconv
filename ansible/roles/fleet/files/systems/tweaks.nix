# Tweaks: scheduling and latency, aimed at games.
#
# A host imports this file by path, from its own module under ../hosts. No
# unit is a flake; ../flake.nix says why, on its `inputs` block.
#
# Everything here gives up some power, throughput or generality to get lower,
# steadier frame times on this host: a Ryzen 5 7600X (6 cores, SMT on, so 12
# threads that can run), 16 GiB RAM with zram as its only swap (./base.nix),
# and a Radeon RX 7600 on amdgpu.
#
# Firmware decides the thread count, not the CPU. SMT can be hidden at the
# CPUID level in UEFI setup, and the kernel cannot switch it back on while
# running. It is not hidden here. Measured: `nproc` says 12,
# /sys/devices/system/cpu/smt/control reads `on`, and /proc/cpuinfo reports 6
# `cpu cores` with 12 `siblings`. SMT was off here once. The argument for that
# was that no sibling then shares a core with the game's threads, and it was
# made for a box running one game on an otherwise quiet system. This box also
# runs a compositor, a browser, an editor and an agent that never leaves, which
# is the whole premise of gameThrottle below. This module does not change the
# firmware setting.
#
# Steam stays per-user, in ../features/gaming/home.nix. Only what cannot be
# per-user lives here. gamescope and GameMode are opt-in per game over there,
# through that module's `gamescope-game` wrapper in a game's launch options.
# The client itself runs plain.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # Units that are never the thing being played. The gamemoded hook below
  # gives them less weight for as long as a game runs.
  #
  # These are globs, because the app-<name>@<hash> instance names systemd makes
  # for desktop launches are not predictable, so exact names would not match.
  # app-steam@* is left out on purpose. That is the cgroup the game itself
  # lands in. See gameThrottle.
  #
  # The list is DERIVED, which is the reason the tier hierarchy exists. It is
  # the tier-1 units the role declares (the fleet's units YAML under
  # `roles: desktop:`) plus each turned-on feature's units. The compiler works
  # it out and writes it into the host's target under ../hosts, so deleting a
  # feature takes its
  # entry with it. A glob that matches nothing is not an error, so a
  # hand-written list used to keep a deleted feature's entry around, quietly
  # doing nothing.
  # The units this desktop de-weights while a game runs.
  #
  # This was `config.fleet.backgroundUnits`, a list the composer grew from the
  # role's own entries plus the units of every feature any account had, sorted.
  # It is written out here because the composer is gone. A feature added to an
  # account does NOT add its units here by itself any more.
  #
  # app-Deadlock* is the mod manager, not the game: ./desktop.nix's scope_of
  # refuses app-steam-app*, which is where Steam puts the title.
  backgroundUnits = [
    "app-Deadlock*"
    "app-code@*.service"
    "app-firefox@*.service"
    "dbus-*-org.freedesktop.Notifications@0.service"
    "journal-agent.service"
    "openclaw.service"
  ];

  # No scheduler can work out which window the user is looking at.
  #
  # Measured with Steam open and no game running, the desktop already used
  # about 44% of one core all the time: the compositor 10.7%, Firefox and its
  # content processes 17%, VS Code 3.8%, steamwebhelper 4.8%. On 12 threads
  # that is about 4% of the machine, so the "it steals a big share" argument is
  # weaker than it was against 6 threads. What still holds is that this is the
  # most *variable* load, so it shows up as frame-time spikes more than as a
  # lower average.
  #
  # That measurement was taken under another desktop, and the compositor is
  # COSMIC's now. The shape of the argument does not change, because the browser
  # and the editor are the same processes. But the 10.7% compositor line is not
  # a number this host has any more, and nothing here has been measured again
  # against the new session.
  #
  # scx_lavd guesses which tasks are latency-critical from how they sleep and
  # wake, and that cannot tell a browser's compositor thread from a game's
  # render thread. CPUWeight can, because somebody told it. CPUWeight is a
  # share of *contested* CPU, not a cap: a de-weighted Firefox still gets every
  # cycle nobody else wants.
  #
  # Two things are out of reach on purpose:
  #   - the compositor is what the game presents through. Giving it less
  #     weight would add latency to the very path this module is about.
  #   - steamwebhelper shares app-steam@<hash>.service with the game, because
  #     every Steam child inherits that cgroup. So CPUWeight cannot tell them
  #     apart. GameMode's renice and scx_lavd sort things out *inside* a
  #     cgroup, while CPUWeight sorts *between* cgroups. They do not
  #     overlap.
  gameThrottle = pkgs.writeShellApplication {
    name = "game-throttle";
    runtimeInputs = [
      pkgs.systemd
    ];
    text = ''
            # gamemoded is a user unit (/etc/systemd/user/gamemoded.service), so this
            # runs as whoever is playing, and their user bus is already in the
            # environment. So no --machine, and no account name written in here.
            if [ "$1" = start ]; then
              weight=20
              # The memory half. CPUWeight sorts out a contested CPU, and nothing in
              # this hook used to sort out contested RAM. Measured on this host, RAM
              # was the bigger problem: 16 GiB total against a Committed_AS of
              # 26 GiB with no game running. So a game whose own resident set is
              # 6.5 to 8 GiB pushes the total past physical memory a few minutes in.
              # The kernel deals with that by compressing anonymous pages into zram
              # at vm.swappiness=180. Once the pages it picks are the GAME's, every
              # touch of one is a major fault that has to decompress before the frame
              # can carry on. The journal shows the shape of it each session: under
              # about 6 minutes of play the game's scope swaps nothing, and by 15
              # minutes it has 1 to 3 GiB in zram.
              #
              # MemoryHigh throttles. It does not cap. Over the line, the cgroup's own
              # tasks get pushed into reclaim and slowed down, but nothing is killed.
              # Killing is MemoryMax, which we do not want here. So this does not
              # limit what the desktop may use. It decides WHOSE pages leave first,
              # and the answer is the browser's rather than the game's.
              #
              # 15% is 2.28 GiB of this host's 15.9. It is a percentage rather than
              # bytes so it follows the machine. On the notification daemon it never
              # bites. On Firefox and VS Code it bites at once and holds them
              # where they are for as long as the game runs. Raise it if the desktop
              # thrashes while a game runs. That stall is this line working, and it is
              # the trade we are making.
              memhigh=15%
              # Stop systemd-coredump generating stack traces for as long as the
              # game runs. See game-coredump-quiet below for what this costs and
              # what it buys. The `|| true` matters: a custom.start that fails
              # stops GameMode from starting at all, and a missing stack trace is
              # not worth losing renice and desiredgov over.
              systemctl start game-coredump-quiet.service || true
            else
              # 100 is systemd's documented default, and it is what these units run
              # at without being told (they report CPUWeight=[not set] until something
              # touches them). So this puts the original behaviour back.
              # `systemctl --user revert <unit>` restores the literal [not set], but
              # it also drops every drop-in on the unit, which breaks far more than
              # undoing one property needs to.
              weight=100
              # MemoryHigh's documented default, and what the units report before
              # anything touches them.
              memhigh=infinity
              systemctl stop game-coredump-quiet.service || true
            fi

            # Find the unit a process is really in. That is the only way to reach an
            # app this desktop launched. A launcher can start everything as a
            # TRANSIENT SCOPE named after the LAUNCHER and its pid, so the unit name
            # says nothing about which app it is. The `app-<name>@<hash>.service`
            # names the glob list was written for are only what some launchers
            # produce, and where they do not, those globs match NOTHING. Measured
            # during a Deadlock session on 2026-12-11, under an earlier desktop: out
            # of the derived list, only two units were ever de-weighted, because
            # those two were the only real services in it. Firefox and VS Code, the two biggest users of the
            # machine and the ones the premise at the top of this file is about, were
            # never touched.
            # The pids running an app, found by its ARGV[0] and not by comm.
            #
            # `pgrep -x "$app"` was here, and it matched NOTHING. /proc/<pid>/comm
            # is capped at 15 characters and Nix wraps the binary, so Firefox runs
            # as `.firefox-wrappe`, never `firefox`. Measured on 2026-12-18:
            # `pgrep -x firefox`, `-x code` and `-x Deadlock` each returned zero
            # pids, so MemoryHigh and CPUWeight reached only openclaw and the
            # notification daemon. That is the very state the comment above
            # says scope_of was written to end. scope_of was right. It was never
            # handed a pid.
            #
            # argv[0] is not truncated. It is read with bash alone, because this
            # hook's PATH holds only what runtimeInputs put there, and a missing
            # tool here fails quietly. Three shapes have to come out the same:
            #
            #   /run/current-system/sw/bin/firefox          -> firefox
            #   /nix/store/..-/opt/Discord/.Discord-wrapped -> Discord
            #   claude                                      -> claude
            #
            # Electron rewrites argv[0] to hold its own arguments, so the cut at
            # the first space comes before the one at the last slash.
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
              # `cat` was here, and coreutils is NOT on this hook's PATH: gamemoded
              # gives it almost nothing, and runtimeInputs above adds only systemd.
              # So the command was not found, `|| return 0` swallowed it, and this
              # function returned nothing for every pid it was ever given. That is
              # the quiet coreutils failure the comment further down warns about,
              # sitting in this file the whole time. Measured on 2026-12-18:
              # MemoryHigh and CPUWeight never reached Firefox even once pids_of
              # was finding its 14 pids.
              #
              # A redirect is a bash builtin and needs nothing on PATH. Under
              # cgroup v2 this file is the single line `0::/<path>`, so one read
              # takes all of it.
              IFS= read -r line <"/proc/$1/cgroup" 2>/dev/null || return 0
              # The last part of the cgroup path.
              line=''${line##*/}
              [ -n "$line" ] || return 0
              case $line in
                # NEVER the game's own scope. Steam puts the title in
                # app-steam-app<appid>-<pid>.scope, and de-weighting that is the one
                # thing this hook must not do. It is the same rule the comment on
                # backgroundUnits states. We enforce it here because this path finds
                # units by process rather than by name, so it could otherwise reach
                # the game by accident.
                app-steam-app*) return 0 ;;
              esac
              printf '%s\n' "$line"
            }

            for glob in ${lib.escapeShellArgs backgroundUnits}; do
              # A glob that matches nothing exits 0, so the `|| true` is extra
              # safety rather than something we need. But writeShellApplication sets
              # `set -euo pipefail`, and a failed custom.start stops GameMode from
              # starting at all, so it stays.
              #
              # No --type=service here. That filter LEAVES OUT SCOPES, so a glob
              # could not have matched a scope-launched app even with the right
              # name.
              units=$(systemctl --user list-units --state=running \
                        --no-legend --plain "$glob") || true

              # An `app-<name>...` entry also means "whatever is running <name>".
              # We look that up in the process table, because the unit name will not
              # say. The transform is plain text work and dull on purpose: drop the
              # `app-` prefix, then drop everything from the first @ or . or *. That
              # turns app-firefox@*.service into firefox, and app-Deadlock* into
              # Deadlock.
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
              # The unit name is the first field. We trim it with parameter
              # expansion instead of `cut`, on purpose. gamemoded runs these hooks
              # with a PATH of its own, pkexec only, so anything not in
              # runtimeInputs above is simply not there. A missing coreutils failed
              # quietly, logging only "Failed to print table: Broken pipe" from the
              # systemctl feeding it. Staying inside bash builtins removes that whole
              # class of problem.
              # One app is many processes, and they can share one
              # scope: Firefox was 14 pids in a single launcher scope on
              # 2026-12-18. Without this guard that is 14 identical
              # set-property calls. They are harmless, because set-property is
              # idempotent, but custom.script_timeout is 10 s and the comment
              # above promises only "a few" calls fit inside it. So each unit is
              # touched once.
              seen=""
              while read -r unit _; do
                [ -n "$unit" ] || continue
                case " $seen " in
                  *" $unit "*) continue ;;
                esac
                seen="$seen $unit"
                # `read -r` keeps backslashes as they are, so the \x20 escapes in the
                # mod manager's unit name survive and set-property takes them word for
                # word.
                #
                # A unit can exit between the listing and this call, which is what the
                # `|| true` is for. Both properties go in one call, because
                # set-property applies a batch all at once. So a unit cannot end up
                # de-weighted on the CPU but uncapped on memory because the second
                # call lost a race with the unit exiting.
                systemctl --user set-property --runtime "$unit" \
                  "CPUWeight=$weight" "MemoryHigh=$memhigh" || true
              done <<<"$units"
            done
    '';
  };
in {
  # Kernel: linux-zen instead of mainline.
  #
  # This is not a version change. Both are 7.3.5, and zen here is 7.3.5-zen1.
  # What it buys is the zen patchset built with CONFIG_ZEN_INTERACTIVE, a set of
  # desktop-leaning defaults with no single headline feature. From the configs
  # both kernels ship, here is what matters:
  #   - CONFIG_PREEMPT=y, so full preemption is the default dynamic model. The
  #     nixpkgs mainline kernel defaults to PREEMPT_LAZY.
  #   - RCU_BOOST and SCHED_HRTICK are on, so RCU readers and the ends of time
  #     slices hold up a woken task less.
  #   - MGLRU is on by default, plus tuned writeback, VM and I/O scheduler
  #     defaults.
  # And here is what is *not* different, even though it is the usual reason
  # people give for zen. nixpkgs already builds mainline with CONFIG_HZ_1000, so
  # the timer tick was never the gap. The scheduler is not swapped either. zen
  # does not carry BORE any more, and both run EEVDF. (services.scx below does
  # swap the scheduler.)
  #
  # The cost is a second kernel to fetch. It lands in the binary cache later
  # than mainline, so now and then a rebuild compiles it.
  #
  # WHICH kernel is not this module's call. The `desktop` role declares it, as
  # data in the fleet's units YAML. The role itself is now just the marker file
  # the desktop role marker. The composer sets boot.kernelPackages from that data,
  # and a host has no option it could use to disagree.

  boot.kernelParams = [
    # PREEMPT_DYNAMIC picks its model at boot. "full" preempts at every point
    # it can, instead of letting the running task finish its slice. That means
    # shorter wakeup latency, and a few percent less throughput on CPU-bound
    # batch work. zen above is already full, so this line is a repeat. It is
    # written down so behaviour does not quietly change if boot.kernelPackages
    # goes back to mainline.
    "preempt=full"

    # The soft-lockup and NMI watchdogs run a timer and a perf counter on
    # every CPU, forever. Turning them off removes that constant per-core
    # interrupt and perf-counter use. The cost is that a hard lockup is no
    # longer logged. The machine just hangs. That is fine on a desktop and not
    # on a server.
    "nowatchdog"
  ];

  # ntsync gives Wine real NT synchronisation primitives in the kernel:
  # mutexes, semaphores and events. It replaces esync and fsync, which fake
  # them with eventfds and file descriptors. It is cheaper per operation and
  # uses far fewer file descriptors. The win shows up most in games that hammer
  # WaitForMultipleObjects, where esync burns CPU inside wine.
  #
  # zen builds it in (CONFIG_NTSYNC=y), so the modprobe below does nothing
  # there. mainline has it as =m with nothing loading it, so this line is what
  # makes /dev/ntsync appear if this host goes back to mainline. Either way, the
  # device would be root-only without a udev rule. Proton 10 and later use it
  # on their own once /dev/ntsync exists. Older Proton needs
  # PROTON_USE_NTSYNC=1 in a game's launch options.
  boot.kernelModules = ["ntsync"];
  # uaccess hands the device to whoever is logged in on the local seat, the
  # same way /dev/dri and friends are handled. No new group to join.
  #
  # The second rule below has nothing to do with ntsync. It shares this
  # attribute only because the option takes one block of lines. It raises the
  # GPU's steady power limit to the ceiling the firmware already allows.
  #
  # Measured with Cyberpunk 2077 at 1080p: the card sat at an average 132 W
  # against a power1_cap of 135 W, pinned at its limit, while gpu_busy_percent
  # held 85 to 95% and the core clock kept dropping toward its lowest DPM
  # state. That is the power limit biting, not heat. The same run stayed at 57
  # to 62 degC, nowhere near the junction limit, and the fan had most of its
  # range left. So the 10 W between the default and the maximum is frame time
  # we are not spending.
  #
  # The range is the SMU's own, not a guess: power1_cap_min 126 W,
  # power1_cap_default 135 W, power1_cap_max 145 W. Writing up to the maximum
  # is inside what the driver allows with no ppfeaturemask change. That is why
  # this does not clash with hardware.amdgpu.overdrive staying off (see the
  # bottom of this file). Overdrive unlocks clock, voltage and fan control,
  # none of which this touches. Checked by hand on this host before it was
  # written down: the write is accepted and the new value reads back.
  #
  # This is applied all the time rather than from the GameMode hook, unlike
  # desiredgov above, because a cap is a ceiling and not a floor. The card
  # still draws only what its workload asks for, so at idle this changes
  # nothing and there is no always-on cost to weigh. It is also not GameMode's
  # gpu.apply_gpu_optimisations, which is rejected at the bottom of this file.
  # That one forces the card OUT of its low DPM states, which does cost at
  # idle.
  #
  # The rule matches the hwmon node's own ATTR{name}, never a DRM index. This
  # host enumerates its only card as card1 today, and that is exactly the
  # assumption the GameMode GPU optimisations are rejected for. PROGRAM reads
  # the ceiling off the device itself, so the number applied is the firmware's
  # and not one copied into this file to go stale when the card changes.
  #
  # This fires when the hwmon device shows up, which is at boot. It is NOT
  # applied again across suspend and resume, because the device is not added
  # again there. Whether the SMU puts the limit back itself on resume has not
  # been measured here. If it turns out it does not, the fix is
  # `udevadm trigger --subsystem-match=hwmon` from
  # powerManagement.resumeCommands. It is left out until something actually
  # shows the need.
  services.udev.extraRules = ''
    KERNEL=="ntsync", MODE="0660", TAG+="uaccess"

    SUBSYSTEM=="hwmon", ATTR{name}=="amdgpu", PROGRAM="${pkgs.coreutils}/bin/cat %S%p/power1_cap_max", ATTR{power1_cap}="%c"
  '';

  # sched_ext: run scx_lavd instead of the kernel's own scheduler.
  #
  # lavd stands for "latency-criticality aware virtual deadline". It watches how
  # often each task sleeps and wakes and how long it runs, works out which ones
  # sit on a latency-critical path, and gives those the short deadlines. That is
  # exactly the shape of a game's render and audio threads. On 12 threads a
  # shader compile, a Nix build or a browser can still crowd the game out, less
  # easily than on the 6 threads this was written against. And no nice value
  # tells the stock scheduler which of them the user is looking at.
  #
  # If it goes wrong, it goes wrong gently. sched_ext watchdogs the BPF
  # scheduler, and if it stalls or misbehaves, it throws it out and falls back
  # to the kernel's own. `enable = false` here turns it off for good.
  #
  # This is `services.scx-loader`, not `services.scx`. nixpkgs replaced the one
  # with the other, and the old name now fails the build instead of being
  # ignored. The daemon is the difference: scx_loader runs the scheduler and
  # carries a D-Bus interface, so `scxctl` can change schedulers without a
  # rebuild.
  #
  # The unit is `scx_loader.service`, with an UNDERSCORE: it comes from the
  # package's own unit file, not from the option name. So the by-hand undo is
  # `systemctl stop scx_loader`. `systemctl stop scx` is the old name and
  # `scx-loader` is the option's spelling; neither is a unit, and both report
  # a cheerful "inactive" for a scheduler that is in fact running. Checked on
  # the deployed system: `systemctl show scx-loader` says LoadState=not-found
  # while scx_lavd is attached.
  #
  # `default_sched` is what it starts with. The module asserts the name against
  # the schedulers in `schedsPackages`, which defaults to `pkgs.scx.rustscheds`;
  # scx_lavd is in that set, checked on this nixpkgs.
  services.scx-loader = {
    enable = true;
    config.default_sched = "scx_lavd";
  };

  # GameMode: the on-demand half of this module. gamemoded applies these while
  # a game runs and undoes them afterwards. That is why the CPU governor is not
  # pinned the rest of the time. This host runs amd-pstate-epp in powersave or
  # balance_performance at idle, and pinning performance all the time would cost
  # idle power and fan noise all day for a benefit only games see.
  #
  # Settings only here. programs.gamemode.enable belongs to the `gamemode`
  # capability, whose body is written in the capabilities YAML and which
  # the `gaming` feature asks for. So the daemon exists whether or not this
  # module is in the imports, and the per-user Steam launcher counts on
  # that.
  # ProcessSizeMax=0 for as long as a game runs, and only then.
  #
  # ./base.nix caps the DISK that core dumps may take. This caps the CPU they
  # cost, which is the other half and the bigger one. Measured on 2026-12-18, a
  # crash-looping overlay dumped core 2.4 times a second, and systemd-coredump
  # held 51% of one core for the whole 40-minute session forking, compressing
  # and tracing each one. A cap on disk does nothing about that.
  #
  # ProcessSizeMax=0 means no core is big enough to analyse, so no stack trace
  # is generated. That is the expensive part. Zero is also the one value that
  # stops the write: coredump.conf(5) says the core goes to
  # /var/lib/systemd/coredump either way "unless ProcessSizeMax= is set to 0".
  # So while a game runs there is no trace AND no file, and MaxUse in
  # ./base.nix governs the rest of the time.
  #
  # It is a drop-in under /run rather than a change to /etc, because /etc is
  # Nix's. systemd-coredump reads /run/systemd/coredump.conf.d/*.conf and a
  # drop-in beats the main file. Each dump spawns a fresh systemd-coredump that
  # parses config as it starts, so writing the file takes effect on the very
  # next crash with nothing to reload.
  #
  # Only while a game runs, because a stack trace is worth having the rest of
  # the time. It is what named the crashing function on 2026-12-18 and turned a
  # vague "something is hitching" into a bug that could be fixed.
  #
  # /run means a game that dies without its `end` hook leaves this behind until
  # reboot. That is the same trade the --runtime flag makes in the hook above,
  # and it fails in the safe direction: the cost is stack traces nobody asked
  # for going missing, not a desktop left broken.
  systemd.services.game-coredump-quiet = {
    description = "Skip core dump stack traces while a game runs";
    # mkdir and rm. A system unit's PATH is not the login shell's.
    path = [pkgs.coreutils];
    serviceConfig = {
      Type = "oneshot";
      # The unit has to stay "active" after ExecStart returns, or systemd would
      # consider it finished and never run ExecStop.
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

  # The hook above runs as whoever is playing, because gamemoded is a user
  # unit. Starting a SYSTEM unit from there goes through polkit, so this says
  # yes for that one unit and nobody else's.
  #
  # Result.YES, not AUTH_ADMIN, because there is nothing to type a password
  # into mid-game and a prompt would just make custom.start time out.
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

  programs.gamemode.settings = {
    general = {
      # amd-pstate-epp honours "performance", and that also pins the energy
      # preference, so clocks ramp up on wakeup instead of after a wait.
      desiredgov = "performance";
      # Everything else drops 10 nice levels below the game. That is extra
      # safety with scx_lavd also running, but it is what gamemoded applies to
      # the game's own threads, and it costs nothing.
      renice = 10;
      # Best-effort class at top priority, so a texture stream or a shader
      # cache write does not queue behind a background download.
      ioprio = 0;
      inhibit_screensaver = 1;
    };

    # The other half: hooks on the way in and the way out. The --runtime flag
    # in the script means the properties vanish on reboot even if `end` never
    # runs, so a crashed game cannot leave the desktop de-weighted forever.
    # gamemode's custom.script_timeout, default 10 s, limits these. A few
    # systemctl calls fit easily inside it. Anything slower added here would be
    # killed half-way through.
    custom = {
      start = "${lib.getExe gameThrottle} start";
      end = "${lib.getExe gameThrottle} end";
    };
  };

  # gamescope is a tiny nested Wayland compositor to run a game inside. It
  # helps latency because the game presents to gamescope, and gamescope owns
  # one surface on the session compositor. So the session compositor's own frame
  # scheduling drops out of the present path. It also lets a game run at its
  # own resolution and refresh rate. The argument is about owning a single
  # surface, not about which compositor owns it.
  #
  # capSysNice is off on purpose. It would wrap gamescope in the NixOS setcap
  # wrapper to grant CAP_SYS_NICE. But gamescope starts from a game's Steam
  # launch options (../features/gaming/home.nix), which means from inside
  # Steam's bubblewrap FHS sandbox, and that sandbox sets PR_SET_NO_NEW_PRIVS.
  # The wrapper cannot raise capabilities under that flag and refuses to start
  # at all: `failed to inherit capabilities: Operation not permitted`, exit 1,
  # before gamescope is even exec'd. To a player that reads as the game dying
  # instantly. It cannot be reached from in there no matter what, and with it
  # off this attribute puts a plain gamescope in systemPackages. Thread
  # priority is not lost either: gamemoded runs outside the sandbox and renices
  # the game over D-Bus, which was the bigger half of what CAP_SYS_NICE bought
  # here.
  programs.gamescope = {
    enable = true;
    capSysNice = false;
  };

  # Spread device interrupts across cores. The default affinity can park the
  # amdgpu and NVMe interrupts on the render thread's CPU, which shows up as
  # frame-time spikes while streaming or loading, rather than as lower average
  # FPS.
  services.irqbalance.enable = true;

  boot.kernel.sysctl = {
    # The ceiling on memory-map descriptors per process. The kernel default is
    # already 1048576, which is enough for nearly everything, but a few DX12
    # games under Proton hit it and die with an allocation failure. This is the
    # value SteamOS ships. It only raises a counter limit, so maps nobody uses
    # cost nothing.
    "vm.max_map_count" = 2147483642;

    # Proactive compaction tidies memory in the background to keep huge pages
    # available. It is a known source of frame-time spikes, and it buys little
    # here, because THP is in madvise mode, so only software that asks gets
    # huge pages. A 0 turns off the background pass. Compaction on demand still
    # happens.
    "vm.compaction_proactiveness" = 0;
  };

  # Audio latency. PipeWire's default quantum of 1024 frames at 48 kHz is about
  # 21 ms of buffering, and 512 halves that. The floor used to be 256, which
  # meant a client asking for less got it, for the whole graph. It is 512 now,
  # so the quantum is a floor rather than a starting point. The trade the 256
  # floor was taken for is the same in kind: the graph gets serviced twice as
  # often as stock, and a moment with the CPU saturated can miss the deadline,
  # which is an xrun and is heard as a click. What changed is who gets to pick
  # the number.
  #
  # Here is why the floor moved, measured rather than guessed: the microphone.
  # What drives this graph is a full-speed USB headset, listed as
  # "Logitech PRO X Wireless Gaming Headset at usb-0000:11:00.4-1.3, full
  # speed" in /proc/asound/card3/stream0. Its capture endpoint reads
  # `0x81 (1 IN) (SYNC)`, which means synchronous with no implicit feedback. So
  # the device never says how far its clock has drifted, and PipeWire
  # rate-matches it blind. A floor of 256 meant any client could pull that
  # device down to 5.3 ms, and one Pulse client is enough to do it.
  # pipewire-pulse's own pulse.min.quantum and pulse.min.req default to
  # 256/48000, EXACTLY that floor, read straight out of the shipped
  # pipewire-pulse.conf. So every browser and every voice chat on this machine
  # asked for it by default and got it. 512 frames is 10.6 ms, still half the
  # stock buffering.
  services.pipewire.extraConfig.pipewire."92-low-latency" = {
    "context.properties" = {
      "default.clock.quantum" = 512;
      "default.clock.min-quantum" = 512;
      "default.clock.max-quantum" = 2048;
    };
  };

  # The same headset's capture node, for what a wireless USB mic needs and a
  # graph-wide number cannot say. This is scoped to this one node. Playback, the
  # HDMI sink and the second USB audio device are left alone.
  #
  # api.alsa.headroom is the number of frames kept in the ALSA buffer beyond the
  # quantum, and it is 0 by default. It is the slack the blind rate-matching
  # above has to work with. With none, a late graph cycle or a drifted device
  # clock is an xrun straight away, and on a capture stream that is heard as the
  # mic dropping a word rather than as a click. 1024 frames costs about 21 ms of
  # latency on this node alone.
  #
  # This matches on node.name, not on the card index. This headset is hw:3 today
  # only because of the order things were found in, which is exactly the
  # assumption the GameMode GPU optimisations are rejected for at the bottom of
  # this file. The leading `~` is WirePlumber's own mark for a regex rather than
  # a plain string.
  #
  # One thing is NOT set here: session.suspend-timeout-seconds = 0. That would
  # hold the PCM open instead of letting WirePlumber close it 5 s after the last
  # client unlinks. (`pw-cli info` reports this node `state: "suspended"`
  # whenever nothing is capturing.) It would fix a second symptom: every
  # push-to-talk release and every browser mute closes the device, and reopening
  # a wireless headset's capture endpoint is not instant, so the start of the
  # next sentence can be lost. But a battery pays for it. The mic endpoint would
  # keep streaming and the headset's radio would never idle. It is rejected on
  # that trade, not because it does not work. If the clipped-first-word symptom
  # outlives the headroom above, this is the knob, and it is one line.
  services.pipewire.wireplumber.extraConfig."92-usb-headset-mic" = {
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
}
