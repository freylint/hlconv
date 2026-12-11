# Tier 1. Tweaks: scheduling and latency, aimed at games.
#
# This file is wired in by NAME. `systems: tweaks:` in ../../meta/units.yml is
# this unit's hand-written data. ../../../../compile_manifest.py works that
# into the generated composer ../composed.nix, and the composer imports this
# file by path. For why a system is a plain module and not a flake, see
# ../flake.nix, on its `inputs` block.
# The contract is the closed schemas in ../../../../compile_manifest.py.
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
  # the tier-1 units the role declares (../../meta/units.yml under
  # `roles: desktop:`) plus each turned-on feature's units. The compiler works
  # it out and writes it into ../composed.nix, so deleting a feature takes its
  # entry with it. A glob that matches nothing is not an error, so a
  # hand-written list used to keep a deleted feature's entry around, quietly
  # doing nothing.
  backgroundUnits = config.fleet.backgroundUnits;

  # No scheduler can work out which window the user is looking at.
  #
  # Measured with Steam open and no game running, the desktop already used
  # about 44% of one core all the time: kwin_wayland 10.7%, Firefox and its
  # content processes 17%, VS Code 3.8%, steamwebhelper 4.8%. On 12 threads
  # that is about 4% of the machine, so the "it steals a big share" argument is
  # weaker than it was against 6 threads. What still holds is that this is the
  # most *variable* load, so it shows up as frame-time spikes more than as a
  # lower average.
  #
  # That measurement was taken under Plasma, and the compositor is niri now.
  # The shape of the argument does not change, because the browser and the
  # editor are the same processes. But the 10.7% compositor line is not a
  # number this host has any more, and nothing here has been measured again
  # against the new session.
  #
  # scx_lavd guesses which tasks are latency-critical from how they sleep and
  # wake, and that cannot tell a browser's compositor thread from a game's
  # render thread. CPUWeight can, because somebody told it. CPUWeight is a
  # share of *contested* CPU, not a cap: a de-weighted Firefox still gets every
  # cycle nobody else wants.
  #
  # Two things are out of reach on purpose:
  #   - the compositor, kwin_wayland then and niri now, is what the game
  #     presents through. Giving it less weight would add latency to the very
  #     path this module is about. Under KWin the lever was which effects run.
  #     Under niri there are no effects to turn off, and the nearest thing is
  #     `animations { off }` in the config ../users/default.nix writes.
  #   - steamwebhelper shares app-steam@<hash>.service with the game, because
  #     every Steam child inherits that cgroup. So CPUWeight cannot tell them
  #     apart. GameMode's renice and scx_lavd sort things out *inside* a
  #     cgroup, while CPUWeight sorts *between* cgroups. They do not
  #     overlap.
  gameThrottle = pkgs.writeShellApplication {
    name = "game-throttle";
    runtimeInputs = [
      pkgs.systemd
      # For `pgrep`. The derived list below names APPS, and under this
      # desktop a unit name does not, so we have to find the app by its
      # binary. See the `app-*` case in the loop.
      pkgs.procps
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
              # bytes so it follows the machine. On waybar and the notification daemon
              # it never bites. On Firefox and VS Code it bites at once and holds them
              # where they are for as long as the game runs. Raise it if the desktop
              # thrashes while a game runs. That stall is this line working, and it is
              # the trade we are making.
              memhigh=15%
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
            fi

            # Find the unit a process is really in. That is the only way to reach an
            # app this desktop launched. niri, through fuzzel, starts everything as a
            # TRANSIENT SCOPE named after the LAUNCHER and its pid, like
            # `app-niri-fuzzel-2263.scope`. So the unit name says nothing about which
            # app it is. The `app-<name>@<hash>.service` names the glob list was
            # written for are what a Plasma-era desktop launch produced. This host
            # has not run Plasma since ../systems/desktop.nix moved to niri, so those
            # globs had been matching NOTHING. Measured during a Deadlock session on
            # 2026-12-11: out of the derived list, only waybar.service and
            # openclaw.service were ever de-weighted, because those two are the only
            # real services in it. Firefox and VS Code, the two biggest users of the
            # machine and the ones the premise at the top of this file is about, were
            # never touched.
            scope_of() {
              local line
              line=$(cat "/proc/$1/cgroup" 2>/dev/null) || return 0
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
                    for pid in $(pgrep -x "$app" 2>/dev/null || true); do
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
              while read -r unit _; do
                [ -n "$unit" ] || continue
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
  # data in ../../meta/units.yml. The role itself is now just the marker file
  # ../roles/desktop.nix. The composer sets boot.kernelPackages from that data,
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
  # to the kernel's own. `systemctl stop scx` undoes it by hand, and
  # enable = false here turns it off for good.
  services.scx = {
    enable = true;
    scheduler = "scx_lavd";
  };

  # GameMode: the on-demand half of this module. gamemoded applies these while
  # a game runs and undoes them afterwards. That is why the CPU governor is not
  # pinned the rest of the time. This host runs amd-pstate-epp in powersave or
  # balance_performance at idle, and pinning performance all the time would cost
  # idle power and fan noise all day for a benefit only games see.
  #
  # Settings only here. programs.gamemode.enable belongs to the `gamemode`
  # capability, whose body is written in ../../meta/capabilities.yml and which
  # the `gaming` feature asks for. So the daemon exists whether or not this
  # module is in the imports, and the per-user Steam launcher counts on
  # that.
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
  # own resolution and refresh rate. This argument was written against KWin and
  # holds under niri unchanged, because it is about owning a single surface, not
  # about which compositor owns it.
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

  # Left off on purpose:
  #
  # - mitigations=off. It is a real win, a few percent, more in syscall-heavy
  #   work. But it turns off the Spectre and Meltdown class of mitigations on a
  #   machine that also browses the web. That is not a performance decision.
  #
  # - hardware.amdgpu.overdrive. It unlocks the amdgpu ppfeaturemask bits for
  #   clock, voltage and fan control, which is what LACT drives. It enables
  #   tuning rather than doing any, and undervolting or overclocking is an
  #   experiment for one piece of silicon during one session at the machine,
  #   not something a flake should hold. The power limit raised in
  #   services.udev.extraRules above needs none of it: power1_cap is writable
  #   inside the SMU's own min and max without this mask.
  #
  # - gamemode's gpu.apply_gpu_optimisations / amd_performance_level = "high".
  #   It forces the GPU out of its lower DPM states while a game runs. It
  #   names the card by DRM index, and this host enumerates its only card as
  #   card1, so it goes quietly wrong the moment that changes. amdgpu DPM also
  #   ramps fast enough already that the gain is hard to measure.
  #
  # - services.ananicy with the CachyOS rules. It nices processes and sets
  #   ioprio per process name out of a rules database. That repeats what
  #   scx_lavd works out on its own, through a daemon that walks /proc all the
  #   time.
  #
  # - VRR. This host cannot do it at all. The connector has no vrr_capable
  #   attribute, and amdgpu creates that only for a sink that advertises
  #   adaptive sync. The display is saying no. kscreen-doctor reported
  #   `Vrr: Never` for HDMI-A-1 while this host ran Plasma. niri has the switch
  #   (`variable-refresh-rate` in an `output` block, which is why the config in
  #   ../users/default.nix does not write one) and the same sink to ask, so the
  #   answer does not change. Do not pass --adaptive-sync to gamescope either
  #   (../features/gaming/home.nix). With no VRR-capable sink it does nothing
  #   at best.
  #
  # - Tearing in fullscreen. This is a REGRESSION, written down rather than
  #   fixed. KWin 6.6.6 shipped AllowTearing with <default>true</default> in
  #   its own share/config.kcfg/kwin.kcfg, and no account overrode it, so this
  #   host had tearing available for the asking. niri 26.04 has no tearing
  #   control at all: `strings` over the binary finds no such config node, and
  #   `niri validate` refuses every spelling of one. So a fullscreen game now
  #   waits for vblank. The cost is up to one frame of latency on a non-VRR
  #   panel. The one lever left is gamescope, which owns its own present path
  #   (../features/gaming/home.nix).
  #
  # - Resizable BAR. Already on in firmware. BAR 0 on this card spans
  #   0xfa00000000-0xfbffffffff, which is all 8 GiB of VRAM.
  #
  # - NVMe scheduler "none". It looks free and is not. The ioprio = 0 above
  #   needs a scheduler to act on it, and under "none" there is no queue to
  #   reorder, so ioprio does nothing. This would quietly delete the tuning
  #   above to save an overhead too small to see on NVMe. kyber, the zen
  #   default, is the only cheap option that still sorts requests. bfq would
  #   honour both ioprio and cgroup IOWeight properly, but it was rejected as
  #   the heaviest on the CPU a 6-thread host was short of, with a note to look
  #   again if the thread count or the RAM grew. The thread count has, 6 to 12.
  #   kyber stays until somebody measures again, not because the original
  #   reason still holds.
  #
  # - IOWeight next to CPUWeight in gameThrottle. systemd maps it onto
  #   io.weight, which is backed by the io.cost controller, and
  #   /sys/fs/cgroup/io.cost.qos is empty here, meaning no device is set up.
  #   Its other reader, io.bfq.weight, needs bfq. So it would set a number
  #   nothing reads, while looking like it worked.
  #
  # Each of the rest is too small to measure on its own:
  #
  # - usbcore.autosuspend=-1. It is 2 seconds here, and a HID device in use
  #   does not autosuspend, so it cannot affect a mouse mid-game. At worst it
  #   touches the first input after an idle pause, and fixing that would cost
  #   idle power on every USB device on the machine. It is also not what was
  #   cutting the mic out, which is the obvious suspect and was checked:
  #   power/control reads `on` for both USB audio devices (046d:0aba, the
  #   headset, and 1130:1620), so runtime suspend never applies to either and
  #   the 2 s delay next to it does nothing. The mic fix is the capture-node
  #   block above.
  #
  # - noatime on /. It saves one metadata write per file per day, which is real
  #   and tiny. It would mean editing ./hardware-nixos.nix, a hand-written
  #   tier-0 module for this one machine, and that coupling costs more than the
  #   write does.
  #
  # - net.ipv4.tcp_congestion_control = "bbr". People suggest this for gaming
  #   all the time, and it aims at the wrong protocol. It governs TCP, and
  #   competitive game traffic is UDP. What keeps a game's packets ahead of an
  #   upload running at the same time is the queue discipline, and
  #   net.core.default_qdisc is already fq_codel by default here. cubic stays.
  #
  # - vm.page-cluster = 0. It is right for zram, and the zramSwap module in
  #   ./base.nix already sets it, so it does not belong here. Repeating it
  #   would hide a future nixpkgs change to that default rather than protect
  #   anything.
}
