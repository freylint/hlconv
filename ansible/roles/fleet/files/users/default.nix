# Tier 3: the home-manager settings every account on every host gets.
#
# Accounts are declared per host in ../../../../inventory/host_vars/<name>.yml,
# and ../composed.nix, which is generated from that file, composes them. This
# file holds only what they share. Optional per-user features are home-manager
# modules in their own feature flakes. A feature named in a host file reaches
# an account through the composer's roster, which imports that feature's
# ../features/<name>/home.nix.
#
# Since niri replaced Plasma 6, this file holds the whole desktop a user sees.
# Plasma shipped a session: a panel, a launcher, notifications, a lock screen
# and a theme, all configured by plasma-manager. niri ships a compositor and
# nothing else, so each of those parts is a separate program named here. The
# system half, which installs the compositor and offers its session to SDDM, is
# ../systems/desktop.nix.
#
# Each part lives here rather than in a feature because a feature is optional
# per account (see ../features/), and an account with no bar, no launcher and no
# way to lock the screen is not a working desktop. So the session is shared,
# just as the Plasma one was.
{
  inputs,
  pkgs,
  lib,
  ...
}: let
  # Breeze Dark, the palette this fleet already looked like. These are the same
  # values ../features/dev/home.nix gives VS Code, so the editor and the desktop
  # around it still match now that neither gets its colours from Plasma.
  breeze = {
    # Window background: the bar, menus, panels.
    window = "#31363b";
    # View background: text views and the lock screen.
    view = "#1b1e20";
    # Alternate background: hovers, inset blocks, and the empty workspace
    # behind the windows, which is where Plasma's plain-colour wallpaper was.
    alternate = "#232629";
    border = "#4d4d4d";
    text = "#fcfcfc";
    textDim = "#7f8c8d";
    # Selection and focus: the focus ring, and the bar's active workspace.
    highlight = "#3daee9";
    positive = "#27ae60";
    neutral = "#f67400";
    negative = "#da4453";
  };

  # The one font this fleet installs, from `fonts.packages` in
  # ../systems/base.nix. It is named once here because four programs below want
  # it written three different ways.
  font = "JetBrainsMono Nerd Font";

  # Everything niri and swayidle are told to run is given as a full store
  # path, never as a bare command name.
  #
  # That matters inside a unit, where it would not in a shell. niri spawns
  # things with the environment it got from its own systemd user service, and
  # swayidle's unit has even less. A bare "foot" works only while the session's
  # PATH happens to hold the per-user profile. That is true today, and quietly
  # untrue inside a unit started before home-manager's profile exists, or from
  # a session started some other way. A store path cannot be missing. If it
  # were, the config would not have built.
  bin = {
    foot = lib.getExe pkgs.foot;
    fuzzel = lib.getExe pkgs.fuzzel;
    niri = lib.getExe pkgs.niri;
    swaylock = lib.getExe pkgs.swaylock;
    wpctl = "${pkgs.wireplumber}/bin/wpctl";
    satellite = lib.getExe pkgs.xwayland-satellite;
  };

  # Put the monitor on its fastest mode at login.
  #
  # niri brings every output up in its preferred mode, which is whatever the
  # monitor's EDID says it prefers. On the panel this fleet drives, a Dell
  # SE2426HG, that is 1920x1080@60, while the hardware also advertises
  # 1920x1080@240. Four times the frames, sitting unused behind a default.
  # Nothing is broken. It is just the slow one of the modes on offer, and
  # nothing on screen tells you so.
  #
  # A script does this instead of one line of KDL. niri's config accepts a
  # literal `output "HDMI-A-1" { mode "1920x1080@240" }`, which is shorter, and
  # this file does not use it on purpose. That would hard-code a connector name
  # and a mode, which are the two things that change when a cable moves to
  # DisplayPort or a different panel is plugged in. And a mode niri cannot set
  # is only a warning, so the failure would be a desktop quietly back at 60 Hz
  # with a line in a log nobody reads. This asks the monitor what it can do and
  # takes the best of it, so it is right on a display this fleet has never
  # seen.
  #
  # It works one output at a time, and it holds the resolution still. The
  # fastest mode overall is usually a smaller one, because this panel will do
  # 640x480 if asked, and shrinking the desktop is not what "maximum refresh
  # rate" means.
  #
  # Using runtimeInputs instead of the full paths in `bin` above gives the same
  # guarantee a different way. writeShellApplication builds the PATH into the
  # script from these two derivations, so nothing here resolves out of the
  # surrounding environment either. It also runs shellcheck at build time, the
  # same deal as `niri validate` below: a build fails instead of a login.
  niriMaxRefresh = pkgs.writeShellApplication {
    name = "niri-max-refresh";
    runtimeInputs = [pkgs.niri pkgs.jq pkgs.coreutils];
    text = ''
      # This unit runs after graphical-session.target, so niri has already told
      # systemd it is ready. Ready is not the same as having found its outputs,
      # and asking too early gets an empty list rather than an error. So try
      # every quarter second for five seconds, then give up and let the real
      # command below fail loudly.
      for _ in {1..20}; do
        niri msg --json outputs | jq -e 'length > 0' >/dev/null 2>&1 && break
        sleep 0.25
      done

      # `current_mode` is a position in `modes`, and it is null for an output
      # that is plugged in but switched off. That is not a failure, just
      # nothing to do, so the jq filter drops it. niri's IPC gives rates in
      # millihertz, and the mode string wants hertz.
      niri msg --json outputs | jq -r '
        to_entries[] | .value as $o
        | select($o.current_mode != null)
        | $o.modes[$o.current_mode] as $cur
        | ([$o.modes[]
            | select(.width == $cur.width and .height == $cur.height)
            | .refresh_rate] | max) as $best
        | select($best > $cur.refresh_rate)
        | "\($o.name) \($cur.width)x\($cur.height)@\($best / 1000)"
      ' | while read -r name mode; do
        # Log to the journal, because this changes what the machine looks
        # like, and a quiet success here looks exactly like the unit never
        # running.
        echo "niri-max-refresh: $name -> $mode"
        niri msg output "$name" mode "$mode"
      done
    '';
  };

  # niri's config, in KDL. It is written out as text instead of built up from
  # Nix options, because this fleet pins one flake.lock (see ../flake.nix, on
  # its `inputs` block). The typed niri module lives in niri's own flake, and
  # that would be a second input to pin for a file this size.
  #
  # The node names and their spellings are niri 26.04's. `niri validate` is
  # what proves that, and it runs at build time below rather than at the next
  # login.
  niriConfig = ''
    // GENERATED from ../users/default.nix in this fleet's flake. An edit here
    // is wiped by the next home-manager activation.

    input {
        keyboard {
            xkb {
                // The session's copy of the layout. SDDM's and the console's
                // copy is `services.xserver.xkb` in
                // ../systems/desktop.nix, which a Wayland compositor does
                // not read. The two have to agree.
                layout "us"
            }
        }

        mouse {
            // Flat 1-to-1 pointer motion, which is what this fleet had
            // under Plasma. It is one line now instead of one block per
            // device. KWin stored pointer settings per device, so every mouse
            // had to be listed by name, vendor and product ID, and a new one
            // quietly got acceleration back. Here libinput is configured by
            // class of device, so there is nothing to keep in step.
            accel-profile "flat"
        }

        // Focus follows the mouse, but only near the focused column.
        // max-scroll-amount="0%" means niri never scrolls the view to follow
        // the pointer, so moving the mouse cannot change which part of the
        // workspace you are looking at.
        focus-follows-mouse max-scroll-amount="0%"

        // Keep the pointer with the window when focus moves by keyboard.
        warp-mouse-to-focus
    }

    layout {
        gaps 8
        // Columns stay where you put them. The focused one is not dragged to
        // the middle of the screen.
        center-focused-column "never"

        preset-column-widths {
            proportion 0.33333
            proportion 0.5
            proportion 0.66667
        }
        default-column-width { proportion 0.5; }

        focus-ring {
            width 2
            active-color "${breeze.highlight}"
            inactive-color "${breeze.border}"
        }

        // One marker, not two. The focus ring already says which window is
        // focused, and a border would spend two more pixels per edge saying
        // the same thing.
        border {
            off
        }

        // The empty workspace behind the windows. This is Plasma's
        // wallpaperPlainColor, for the same reason it was a plain colour
        // there. An image wallpaper keeps a decoded copy in memory for as
        // long as the session runs, about 8 MiB of pixels at this display's
        // 1920x1080, and more with its scaled caches. A compositor that is
        // not drawing one has nothing to keep.
        background-color "${breeze.alternate}"
    }

    // Turn client-side decorations off wherever the client will listen. A
    // tiling compositor draws the window edges, so a title bar is wasted
    // rows.
    prefer-no-csd

    screenshot-path "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png"

    // The key-bind cheat sheet (Mod+Shift+/) is still bound. It just does not
    // pop up at every login.
    hotkey-overlay {
        skip-at-startup
    }

    // Animations off. This is the same call as Plasma's
    // AnimationDurationFactor=0 and its switched-off KWin effects, for the
    // same reason. Every frame of an animation is a frame the GPU spends on
    // the desktop instead of on whatever is running in it, and this host is
    // tuned for games (see ../systems/tweaks.nix).
    animations {
        off
    }

    cursor {
        // This matches `home.pointerCursor` below, which is what GTK, Qt and
        // the XWayland clients read. niri keeps its own copy because it draws
        // the cursor itself.
        xcursor-theme "Adwaita"
        xcursor-size 24
        hide-when-typing
    }

    // X11, only when something needs it. niri is Wayland only.
    // xwayland-satellite is a tiny rootless XWayland bridge. niri starts it
    // when something connects to the X11 socket, and it shuts down with the
    // session. So Steam, the games and any Electron app that has not moved to
    // Wayland all work with no X server running for the session itself (see
    // ../systems/desktop.nix, on the missing services.xserver.enable). The
    // path is written out in full because niri would otherwise look for the
    // binary on its own PATH, and inside a systemd user unit that is not the
    // login shell's PATH.
    xwayland-satellite {
        path "${bin.satellite}"
    }

    // No spawn-at-startup for the bar, the notification daemon or the idle
    // watchdog. Each of those three is a systemd user unit home-manager
    // generates below, tied to graphical-session.target, which niri's own unit
    // is part of. Spawning them here as well would start two of each.

    // Games: fullscreen from the start, with no gaps around them. The app-id
    // is Steam's, so this covers anything launched through Steam, including
    // through the gamescope wrapper in ../features/gaming/home.nix, whose
    // nested compositor shows up as one window.
    window-rule {
        match app-id=r#"^steam_app_"#
        open-fullscreen true
    }

    // Dialogs and other floating windows get rounded corners. Tiled windows
    // do not, because a tiled corner has no background behind it to round
    // against.
    window-rule {
        match is-floating=true
        geometry-corner-radius 4
        clip-to-geometry true
    }

    binds {
        // The cheat sheet for everything below.
        Mod+Shift+Slash { show-hotkey-overlay; }

        // The three things a session cannot do without: a terminal, a way to
        // start a program, and a way to lock the screen. Plasma locked on
        // Meta+L, which is niri's focus-right bind, so the locker is on
        // Mod+Alt+L, where niri's own docs put it.
        Mod+Return hotkey-overlay-title="Open a terminal" { spawn "${bin.foot}"; }
        Mod+D hotkey-overlay-title="Run an application" { spawn "${bin.fuzzel}"; }
        // This goes through loginctl instead of straight to swaylock. That
        // marks the logind session locked, which is what the `lock` event in
        // the swayidle config below answers. So the screen locks exactly
        // once, however it was asked for, and `loginctl unlock-session`
        // works.
        Mod+Alt+L hotkey-overlay-title="Lock the screen" { spawn "${pkgs.systemd}/bin/loginctl" "lock-session"; }

        Mod+Q { close-window; }
        // Asks before it kills the session. A compositor saves nothing for
        // you.
        Mod+Shift+E { quit; }

        // Focus, with the arrows and with the home-row letters. A scrolling
        // tiling layout is one row of columns per workspace, so left and
        // right move between columns, and up and down move inside one.
        Mod+Left  { focus-column-left; }
        Mod+Right { focus-column-right; }
        Mod+Up    { focus-window-up; }
        Mod+Down  { focus-window-down; }
        Mod+H     { focus-column-left; }
        Mod+L     { focus-column-right; }
        Mod+J     { focus-window-down; }
        Mod+K     { focus-window-up; }

        // The same left and right movement on the wheel. A scrolling layout
        // runs sideways, but a mouse wheel only reports up-and-down ticks, so
        // Mod plus an ordinary scroll walks the strip. cooldown-ms slows it
        // down, because one flick of a free-spinning wheel sends a dozen
        // ticks, and without the cooldown the view would shoot past every
        // column at once. A tilting wheel keeps its own axis below.
        Mod+WheelScrollDown  cooldown-ms=150 { focus-column-right; }
        Mod+WheelScrollUp    cooldown-ms=150 { focus-column-left; }
        Mod+WheelScrollRight cooldown-ms=150 { focus-column-right; }
        Mod+WheelScrollLeft  cooldown-ms=150 { focus-column-left; }

        // Move the focused window, same keys plus Ctrl.
        Mod+Ctrl+Left  { move-column-left; }
        Mod+Ctrl+Right { move-column-right; }
        Mod+Ctrl+Up    { move-window-up; }
        Mod+Ctrl+Down  { move-window-down; }

        // Move windows in and out of columns: pull the window on the right
        // into this column, or push it back out.
        Mod+Comma  { consume-or-expel-window-left; }
        Mod+Period { consume-or-expel-window-right; }

        // Sizes. The preset widths are the `preset-column-widths` above.
        Mod+R { switch-preset-column-width; }
        Mod+F { maximize-column; }
        Mod+Shift+F { fullscreen-window; }
        Mod+V { toggle-window-floating; }
        Mod+Minus { set-column-width "-10%"; }
        Mod+Equal { set-column-width "+10%"; }

        // Workspaces come and go in niri, and there is always exactly one
        // empty one at the end. So these nine are addresses, not a fixed
        // set.
        Mod+1 { focus-workspace 1; }
        Mod+2 { focus-workspace 2; }
        Mod+3 { focus-workspace 3; }
        Mod+4 { focus-workspace 4; }
        Mod+5 { focus-workspace 5; }
        Mod+6 { focus-workspace 6; }
        Mod+7 { focus-workspace 7; }
        Mod+8 { focus-workspace 8; }
        Mod+9 { focus-workspace 9; }
        Mod+Ctrl+1 { move-column-to-workspace 1; }
        Mod+Ctrl+2 { move-column-to-workspace 2; }
        Mod+Ctrl+3 { move-column-to-workspace 3; }
        Mod+Ctrl+4 { move-column-to-workspace 4; }
        Mod+Ctrl+5 { move-column-to-workspace 5; }
        Mod+Ctrl+6 { move-column-to-workspace 6; }
        Mod+Ctrl+7 { move-column-to-workspace 7; }
        Mod+Ctrl+8 { move-column-to-workspace 8; }
        Mod+Ctrl+9 { move-column-to-workspace 9; }
        Mod+Page_Down { focus-workspace-down; }
        Mod+Page_Up { focus-workspace-up; }

        // Every window at once, zoomed out. This is niri's own overview, the
        // nearest thing to Plasma's Overview effect.
        Mod+Tab { toggle-overview; }

        // Screenshots, saved to `screenshot-path` above. Print on its own
        // opens niri's region selector. The other two happen at once.
        Print { screenshot; }
        Ctrl+Print { screenshot-screen; }
        Alt+Print { screenshot-window; }

        // Volume, on the keys a keyboard labels for it. allow-when-locked is
        // set because muting a machine you walked away from needs no
        // privilege.
        XF86AudioRaiseVolume allow-when-locked=true { spawn "${bin.wpctl}" "set-volume" "@DEFAULT_AUDIO_SINK@" "5%+"; }
        XF86AudioLowerVolume allow-when-locked=true { spawn "${bin.wpctl}" "set-volume" "@DEFAULT_AUDIO_SINK@" "5%-"; }
        XF86AudioMute allow-when-locked=true { spawn "${bin.wpctl}" "set-mute" "@DEFAULT_AUDIO_SINK@" "toggle"; }
        XF86AudioMicMute allow-when-locked=true { spawn "${bin.wpctl}" "set-mute" "@DEFAULT_AUDIO_SOURCE@" "toggle"; }

        // Blank the screen now, without locking it.
        Mod+Shift+P { power-off-monitors; }
    }
  '';
in {
  # home-manager reuses the system nixpkgs and installs through
  # users.users.*.packages.
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;

  # Rename a dotfile that is already there to *.backup instead of stopping
  # activation.
  home-manager.backupFileExtension = "backup";

  # Gives home-manager modules access to `inputs`, such as a feature's
  # ../features/<name>/home.nix.
  home-manager.extraSpecialArgs = {inherit inputs;};

  home-manager.sharedModules = [
    {
      # home.stateVersion is left unset on purpose. The composer sets it per
      # account in the roster module (../composed.nix), from the host's
      # stateVersion, so the system release and the home-manager release
      # cannot disagree.

      # niri's config, checked by niri at build time. The compositor checks its
      # config at startup and falls back to its defaults when it cannot parse
      # one. In a login-manager session that means a desktop with none of the
      # binds below and no way to tell why. Running the same check inside a
      # derivation turns that into a build failure, which is the one place a
      # mistake is cheap.
      #
      # `niri validate` reads the file and exits non-zero on an unknown node, a
      # bad colour or a key it cannot parse. It is the same code the compositor
      # uses, so there is no second version to keep in step.
      xdg.configFile."niri/config.kdl".source =
        pkgs.runCommand "niri-config.kdl" {
          nativeBuildInputs = [pkgs.niri];
          text = niriConfig;
          passAsFile = ["text"];
        } ''
          # niri writes its log to stderr, and it reads nothing out of $HOME
          # when you give it a config path. It does want a $HOME to exist,
          # though.
          export HOME=$TMPDIR
          niri validate -c "$textPath"
          cp "$textPath" "$out"
        '';

      # The terminal. This replaces Konsole, which came with Plasma. foot is a
      # Wayland-only terminal with no toolkit behind it, which is most of why
      # it starts in under ten milliseconds.
      programs.foot = {
        enable = true;
        settings = {
          main = {
            font = "${font}:size=11";
            pad = "4x4";
          };
          # The Breeze ANSI palette Konsole was set up with, written foot's
          # way: six hex digits and no leading hash.
          colors = {
            background = lib.removePrefix "#" breeze.view;
            foreground = lib.removePrefix "#" breeze.text;
            regular0 = "232629";
            regular1 = "ed1515";
            regular2 = "11d116";
            regular3 = "f67400";
            regular4 = "1d99f3";
            regular5 = "9b59b6";
            regular6 = "1abc9c";
            regular7 = "fcfcfc";
            bright0 = "7f8c8d";
            bright1 = "c0392b";
            bright2 = "1cdc9a";
            bright3 = "fdbc4b";
            bright4 = "3daee9";
            bright5 = "8e44ad";
            bright6 = "16a085";
            bright7 = "ffffff";
          };
        };
      };

      # The launcher. This replaces KRunner, minus its file-search half. This
      # file had already turned that off, along with Baloo, the KDE indexer
      # behind it. Measured on this host, that index held about 120 MiB of
      # memory while covering 36 files.
      programs.fuzzel = {
        enable = true;
        settings = {
          main = {
            font = "${font}:size=11";
            terminal = bin.foot;
            layer = "overlay";
            width = 45;
            lines = 12;
          };
          colors = {
            background = "${lib.removePrefix "#" breeze.window}f2";
            text = "${lib.removePrefix "#" breeze.text}ff";
            match = "${lib.removePrefix "#" breeze.highlight}ff";
            selection = "${lib.removePrefix "#" breeze.highlight}ff";
            selection-text = "${lib.removePrefix "#" breeze.text}ff";
            border = "${lib.removePrefix "#" breeze.highlight}ff";
          };
          border.width = 2;
        };
      };

      # The bar. This replaces the Plasma panel. `niri/workspaces` and
      # `niri/window` are waybar 0.15's own niri modules, and they read the
      # compositor's IPC socket instead of guessing.
      programs.waybar = {
        enable = true;
        # The systemd user unit, tied to graphical-session.target. That is why
        # niri's config above spawns nothing: the session manager starts the
        # bar and restarts it if it dies.
        systemd.enable = true;
        settings.mainBar = {
          layer = "top";
          position = "top";
          height = 28;
          spacing = 8;
          modules-left = ["niri/workspaces" "niri/window"];
          modules-center = ["clock"];
          modules-right = ["pulseaudio" "cpu" "memory" "tray"];
          "niri/window".max-length = 80;
          clock = {
            format = "{:%a %d %b  %H:%M}";
            tooltip-format = "<tt>{calendar}</tt>";
          };
          # Percentages, not a graph. A graph redraws on every tick, and the
          # point of these two is to spot a runaway process.
          cpu.format = "cpu {usage}%";
          memory.format = "mem {percentage}%";
          pulseaudio = {
            format = "vol {volume}%";
            format-muted = "muted";
            # The one thing here you can click. There is no system tray
            # applet for audio any more.
            on-click = "${bin.wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle";
          };
          tray.spacing = 8;
        };
        # Plain, flat, and no blur. The Plasma panel's blur effect was the
        # most expensive thing in the old session: an offscreen texture and a
        # multi-pass shader every single frame, without a break, because a
        # panel is always on screen. A bar with a solid background costs one
        # quad.
        style = ''
          * {
            font-family: "${font}";
            font-size: 11pt;
            border: none;
            border-radius: 0;
            min-height: 0;
          }

          window#waybar {
            background: ${breeze.window};
            color: ${breeze.text};
          }

          #workspaces button {
            padding: 0 8px;
            color: ${breeze.textDim};
            background: transparent;
          }

          #workspaces button.active {
            color: ${breeze.text};
            box-shadow: inset 0 -2px ${breeze.highlight};
          }

          #workspaces button.urgent {
            color: ${breeze.negative};
          }

          #window,
          #clock,
          #cpu,
          #memory,
          #pulseaudio,
          #tray {
            padding: 0 8px;
          }

          #window {
            color: ${breeze.textDim};
          }

          #pulseaudio.muted {
            color: ${breeze.neutral};
          }
        '';
      };

      # Notifications. This replaces Plasma's. mako speaks the same
      # org.freedesktop.Notifications interface, so every app that sent
      # notifications before still does.
      #
      # There is no systemd unit here, unlike the bar and the idle watchdog
      # below. This module writes a config and registers the package with
      # D-Bus, so the first notification starts the daemon and the session
      # never does. That is also why ../../meta/units.yml points the GameMode
      # hook at it by bus name through a glob (a short-lived
      # `dbus-*-...@0.service`) instead of as mako.service, which would match
      # nothing.
      services.mako = {
        enable = true;
        settings = {
          font = "${font} 11";
          background-color = breeze.window;
          text-color = breeze.text;
          border-color = breeze.highlight;
          border-size = 2;
          border-radius = 4;
          default-timeout = 8000;
          # Top right, clear of the bar.
          anchor = "top-right";
          margin = "36,8,8,8";
          max-visible = 5;
        };
      };

      # The lock screen. `-f` makes swaylock go into the background only after
      # the screen is covered, which is what makes it safe to call from the
      # idle watchdog and from before-sleep. swayidle waits for the command, so
      # a closing lid or a suspend cannot beat the locker to it.
      programs.swaylock = {
        enable = true;
        settings = {
          color = lib.removePrefix "#" breeze.view;
          inside-color = lib.removePrefix "#" breeze.window;
          ring-color = lib.removePrefix "#" breeze.highlight;
          key-hl-color = lib.removePrefix "#" breeze.positive;
          bs-hl-color = lib.removePrefix "#" breeze.negative;
          text-color = lib.removePrefix "#" breeze.text;
          indicator-radius = 90;
          indicator-thickness = 8;
          # No image to decode and keep in memory, for the same reason the
          # background above is a plain colour.
          #
          # ignore-empty-password is left unset on purpose. It makes the locker
          # refuse to submit an empty password at all, and that would lock
          # ./media.nix out of its own session with no way back except another
          # TTY. That account's `hashedPassword` is the empty string, so its
          # whole login is pressing Enter. pam_unix lets in an account with an
          # empty hash whatever `allowNullPassword` says (nixpkgs
          # nixos/modules/security/pam.nix says so on that option), so
          # submitting it was the only missing piece.
          show-failed-attempts = true;
        };
      };

      # The idle watchdog. This replaces kscreenlocker's timeout and
      # powerdevil's display blanking, which were two separate Plasma parts.
      # swayidle is one program reading the Wayland idle protocol.
      #
      # Ten minutes to lock, eleven to blank. That is the shared default, and
      # ./gen.nix overrides it for the account that sits at this machine.
      services.swayidle = {
        enable = true;
        timeouts = [
          {
            timeout = 600;
            command = "${bin.swaylock} -f";
          }
          {
            timeout = 660;
            command = "${bin.niri} msg action power-off-monitors";
          }
        ];
        events = {
          # Lock before the machine suspends, so it cannot wake up
          # unlocked.
          before-sleep = "${bin.swaylock} -f";
          # Also lock whenever anything asks logind to. The Mod+Alt+L bind
          # goes through `loginctl lock-session` for exactly this, so there is
          # one path to a locked screen instead of two.
          lock = "${bin.swaylock} -f";
        };
      };

      # Put every monitor on its fastest mode, once, at login. The script and
      # the reasoning are in the `let` block above.
      #
      # This is a unit rather than niri's `spawn-at-startup`, for the same
      # reason the KDL above gives for the bar, the notification daemon and the
      # idle watchdog. This session's run-once work belongs to systemd, so
      # there is one place to ask whether it ran and one journal to read when it
      # did not. `systemctl --user status niri-max-refresh` answers both.
      systemd.user.services.niri-max-refresh = {
        Unit = {
          Description = "Set every niri output to its highest refresh rate";
          # After, not Before. niri.service is Type=notify and declares
          # itself Before=graphical-session.target, so by the time the target
          # is up, the compositor has said it is ready and its IPC socket
          # exists. This is the same ordering waybar uses, for the same
          # reason.
          After = ["graphical-session.target"];
          PartOf = ["graphical-session.target"];
        };
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe niriMaxRefresh;
          # The mode outlasts the process, so the unit has nothing to hold
          # open. Without this, systemd reports it `inactive (dead)` the moment
          # it finishes, which reads as if it never ran.
          RemainAfterExit = true;
        };
        Install.WantedBy = ["graphical-session.target"];
      };

      # GTK, which is now the toolkit the desktop's own parts use, like the
      # portals and the file chooser, as well as several apps.
      gtk = {
        enable = true;
        theme = {
          name = "Adwaita-dark";
          package = pkgs.gnome-themes-extra;
        };
        iconTheme = {
          name = "Adwaita";
          package = pkgs.adwaita-icon-theme;
        };
      };

      # The dark-mode preference libadwaita and the GTK portal read. GTK 4
      # apps ignore the theme name above and ask the settings portal instead,
      # so without this one key a GTK 4 app shows up light on a dark
      # desktop.
      dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";

      # Qt apps, like Kate on ./gen.nix and anything else with a Qt UI, used
      # to take their look from Plasma's platform theme, which is gone. "gtk3"
      # points them at the GTK theme above, so one palette covers both
      # toolkits.
      qt = {
        enable = true;
        platformTheme.name = "gtk3";
      };

      # The cursor, for GTK, Qt and the XWayland clients. niri draws its own
      # from the `cursor` block in the config above. This is what everything
      # else reads, and the two name the same theme on purpose.
      home.pointerCursor = {
        name = "Adwaita";
        package = pkgs.adwaita-icon-theme;
        size = 24;
        gtk.enable = true;
      };

      home.packages = [
        # Copy and paste between Wayland clients and the command line. It is
        # also what several of the apps in ../features/ call out to for their
        # own clipboard work.
        pkgs.wl-clipboard
        # `notify-send`, so a script can reach the notification daemon above,
        # and so there is a way to prove it is running.
        pkgs.libnotify
      ];
    }
  ];
}
