# Tier 1, and only for some roles: the graphical desktop, which here means
# niri, SDDM and autologin.
#
# This file is wired in by name. `systems: desktop:` in ../../meta/units.yml is
# this unit's hand-written data. ../../../../compile_manifest.py works that
# into the generated composer ../composed.nix, and the composer imports this
# file by path. A system is a plain module, not a flake, and the reason is in
# ../flake.nix, on its `inputs` block.
# The contract is the closed schemas in ../../../../compile_manifest.py.
#
# Not every host gets this. The `desktop` role names this system in
# ../../meta/units.yml (`roles: desktop: systems:`), so a headless builder
# never evaluates it. It used to be part of ./base.nix, which made that file a
# desktop config.
#
# The work is split in two. What the machine provides is here. What an account
# sees is in ../users/default.nix. niri's NixOS module installs the compositor,
# registers its session with the display manager, ships the user units and
# wires up the portals. The key binds, the bar, the launcher, the notifications
# and the lock screen all belong to home-manager. A compositor nobody has
# configured starts up and shows an empty screen, so the two halves are only
# useful together. Only one of them is privileged.
{
  config,
  lib,
  pkgs,
  ...
}: {
  # niri is a scrollable-tiling Wayland compositor, used here instead of
  # Plasma 6.
  #
  # The module is nixpkgs' nixos/modules/programs/wayland/niri.nix, and it
  # brings more than the package. It adds niri to
  # `services.displayManager.sessionPackages`, which is how SDDM below can
  # offer a "niri" session at all. It installs niri.service and
  # niri-shutdown.target for the user manager. It turns on xdg-desktop-portal
  # with the GNOME and GTK backends, which cover screencasting, the file
  # chooser and notifications. And it enables gnome-keyring, which is the
  # Secret Service the Proton VPN app in ../features/vpn/home.nix stores its
  # credentials through now that kwalletd is gone.
  programs.niri.enable = true;

  # There is no services.xserver.enable here, on purpose. Plasma 6 needed it
  # for SDDM's X11 greeter. niri is Wayland only, and the X11 clients that are
  # left, which are Steam, the games, and Electron apps that have not moved to
  # Wayland, reach X through xwayland-satellite. niri starts that on demand, at
  # the first connection to the X11 socket, from the `xwayland-satellite` block
  # in the config this fleet writes for every account
  # (../users/default.nix). So an X server exists only while something is using
  # one, and nothing on this host runs one for the session itself.
  services.displayManager.sddm = {
    enable = true;
    # Needed now that there is no X server for the greeter to use. SDDM's own
    # Wayland greeter is what shows the session list the niri module registered
    # above.
    wayland.enable = true;
  };

  # Which session a login gets when nothing else says. Naming it stops SDDM
  # using "whatever sorts first in SessionDir". It is the only session this role
  # installs today, so this line is really about tomorrow: adding a second one
  # must not quietly change what an ordinary login lands in. It is the same
  # name the autologin drop-in below falls back to.
  services.displayManager.defaultSession = "niri";

  # The keyboard layout for everything outside the session, which means SDDM's
  # greeter and the virtual console. niri does not read this option, because a
  # Wayland compositor owns its own xkb state. The session's copy is the
  # `input { keyboard { xkb { layout } } }` block in ../users/default.nix, and
  # the two have to agree. Both say "us", which is also xkb's default, so if
  # they ever disagreed the cost would be small. It is written in both places
  # because a layout that quietly differs between the login prompt and the
  # desktop is the kind of thing nobody wants to debug twice.
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # The password dialog. Plasma used to provide this, and no compositor does.
  # With no agent running in the session, a polkit action that needs a password
  # has nowhere to ask, and the caller just gets "not authorized". The Proton
  # VPN app (../features/vpn/home.nix) is the obvious user of it, although the
  # `networkmanager` capability in ../../meta/capabilities.yml is what keeps it
  # from needing one for an ordinary connect.
  #
  # This is a system-level user unit, not a home-manager one. It belongs to the
  # graphical session every account on this role gets, exactly like
  # niri.service above, and an account cannot be trusted to run its own
  # password agent. That is tier 1's job.
  systemd.user.services.polkit-gnome-authentication-agent-1 = {
    description = "polkit authentication agent for the niri session";
    wantedBy = ["graphical-session.target"];
    partOf = ["graphical-session.target"];
    after = ["graphical-session.target"];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
      Restart = "on-failure";
      RestartSec = 1;
      TimeoutStopSec = 10;
    };
  };

  # The PAM stack swaylock checks passwords against. ../users/default.nix runs
  # swaylock, from swayidle and from a key bind. The empty attrset still does
  # real work: it generates /etc/pam.d/swaylock with the fleet's default rules.
  # Without that file, swaylock cannot be unlocked at all. pam_start fails, the
  # password is refused whatever you type, and the only way out of a locked
  # screen is another TTY. Checking the password itself goes through NixOS's
  # setuid unix_chkpwd helper, so the locker needs no privileges of its own.
  security.pam.services.swaylock = {};

  # There is no security.pam.services.sddm.enableGnomeKeyring here, on purpose.
  # The greeter already unlocks the keyring without it.
  #
  # niri's module turns gnome-keyring on, because it is the session's Secret
  # Service now that kwalletd is gone, and ../features/vpn/home.nix stores
  # credentials through it. That module also wires pam_gnome_keyring into the
  # `login` PAM service. SDDM's generated stack hands off to login instead of
  # standing on its own. Measured on the built system, /etc/pam.d/sddm is four
  # lines: `account include login`, `auth substack login`, `password substack
  # login`, `session include login`. And login's own stack carries
  # pam_gnome_keyring at auth, password and session (`auto_start`). So the
  # password typed at the greeter reaches the keyring, and the daemon starts
  # unlocked. Setting the option as well evaluated to `true` and emitted
  # nothing, so that line would only look like it was doing the work.
  #
  # The autologin path does not unlock the keyring, and cannot.
  # /etc/pam.d/sddm-autologin replaces the auth stack with pam_permit, so no
  # password is ever proved and there is nothing to unlock the keyring with. An
  # autologin session asks on first use, which is the honest behaviour.

  # Log in the account that asked for the `autologin` capability, but only if
  # it was the last account to log in successfully. SDDM's [Autologin] has no
  # such condition, so this oneshot unit reads SDDM's state file just before the
  # greeter starts and writes, or removes, an autologin drop-in to match. If
  # anybody else logged in last, say "media", there is no drop-in and the normal
  # greeter appears. The account name comes from the bus instead of being
  # written into a tier-1 module, so this unit exists only while some account
  # asks for it.
  systemd.services.sddm-autologin-last-user = lib.mkIf (config.services.fleet.autologinUser != null) {
    description = "Enable SDDM autologin only if ${config.services.fleet.autologinUser} logged in last";
    wantedBy = ["display-manager.service"];
    before = ["display-manager.service"];
    path = with pkgs; [
      coreutils
      gawk
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      user=${config.services.fleet.autologinUser}
      state=/var/lib/sddm/state.conf
      dropin=/etc/sddm.conf.d/50-autologin-last-user.conf

      field() {
        awk -v key="$1" '
          /^\[/ { section = $0; next }
          section == "[Last]" && index($0, key "=") == 1 {
            sub(key "=", ""); value = $0
          }
          END { print value }
        ' "$state"
      }

      if [ ! -r "$state" ] || [ "$(field User)" != "$user" ]; then
        rm -f "$dropin"
        exit 0
      fi

      # [Last] Session is a full /nix/store path, and that goes stale on a
      # rebuild. So keep only the filename and let SDDM find it in its current
      # SessionDir.
      session=$(field Session)
      session=''${session##*/}
      # The fallback is this role's only session now. It used to be
      # plasma.desktop. If a stale state.conf names a session SDDM can no
      # longer find, it falls back here instead of to a desktop that is not
      # installed.
      [ -n "$session" ] || session=niri.desktop

      install -Dm0644 /dev/stdin "$dropin" <<EOF
      [Autologin]
      User=$user
      Session=$session
      Relogin=false
      EOF
    '';
  };
}
