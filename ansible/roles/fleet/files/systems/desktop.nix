# The graphical desktop: COSMIC for the session, and greetd with tuigreet for
# login.
#
# A host imports this file by path, from its own module under ../hosts. No
# unit is a flake; ../flake.nix says why, on its `inputs` block.
#
# The work is split in two. What the machine provides is here. What an account
# sees is in ../users/default.nix.
{
  config,
  lib,
  pkgs,
  ...
}: {
  # COSMIC. This one option installs the session, its apps and its portal, and
  # registers the session with the display manager, which is how tuigreet
  # below finds it. It also turns on dconf, gnome-keyring and polkit, so none
  # of those are set again in this file.
  #
  # There is no services.xserver.enable here, on purpose. The session is
  # Wayland, and the X11 clients that are left -- Steam, the games, and
  # Electron apps that have not moved -- reach X through the Xwayland that
  # COSMIC's compositor starts itself. So an X server exists only while
  # something is using one.
  #
  # The COSMIC greeter is not enabled. tuigreet is the greeter, on purpose.
  services.desktopManager.cosmic.enable = true;

  # The keep-awake applet. It adds a coffee-cup button that stops the screen
  # from going idle or locking while it is on. The package only makes the
  # applet available. Putting it on the panel is done in COSMIC Settings,
  # under Desktop, then Panel, then Configure panel applets. That choice is
  # kept per account, so it is not set in this file.
  environment.systemPackages = [pkgs.cosmic-ext-applet-caffeine];

  # greetd, with tuigreet as the greeter.
  #
  # tuigreet draws in a terminal on a VT. A graphical greeter needs a
  # compositor of its own to draw, which means a second graphics stack running
  # before anybody has logged in. A greeter on a VT needs none.
  #
  # `--remember` and `--remember-user-session` make it reopen on the account
  # and the session that last worked, so the common case is pressing Enter.
  # They write to /var/lib/greetd, which `greetd`'s own StateDirectory covers.
  #
  # `--sessions` points at the directory that `sessionPackages` fills. That is
  # the `sessionData.desktops` package. It is NOT
  # /run/current-system/sw/share/wayland-sessions: nothing links that path, so
  # tuigreet found no sessions there and offered only a bare shell. COSMIC puts
  # its session in the package named below.
  services.greetd = {
    enable = true;
    settings.default_session = {
      command = lib.concatStringsSep " " [
        "${pkgs.tuigreet}/bin/tuigreet"
        "--time"
        "--remember"
        "--remember-user-session"
        "--sessions ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
        # No --greeting. greetd splits this command itself rather than handing
        # it to a shell, so quotes around a value are passed through as part of
        # it and the banner would read 'nixos' with the quotes in it. A greeting
        # is not worth a quoting bug in the one program that stands between a
        # boot and a login.
      ];
      # greetd's own unprivileged account. It exists only to draw the prompt;
      # the session it starts runs as whoever logged in.
      user = "greeter";
    };
  };

  # No services.greetd.vt here. nixpkgs removed that option, and removed it
  # loudly: the build fails with "no longer has any effect" rather than
  # carrying on with the VT silently ignored. The greeter takes the VT the
  # module picks, and getty on it is disabled by the same module, so there is
  # no conflict to resolve by hand.

  # Stop the boot messages landing on top of the prompt.
  #
  # greetd starts as soon as its VT is free, which can be before the last
  # kernel and systemd lines are printed. Without this the greeter draws and
  # is then scribbled over, and the fix people reach for is a `sleep`. This is
  # the same thing done properly: the kernel keeps quiet on the console from
  # here on.
  boot.kernelParams = ["quiet"];
  boot.consoleLogLevel = 0;

  # The keyboard layout for everything outside the session, which means the
  # greeter and the virtual console. A Wayland compositor owns its own xkb
  # state, so COSMIC reads its own copy, and the two have to agree. Both say
  # "us", which is also xkb's default, so if they ever disagreed the cost
  # would be small. It is written in both places because a layout that quietly
  # differs between the login prompt and the desktop is the kind of thing
  # nobody wants to debug twice.
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # The PAM stack greetd checks passwords against. Without this file greetd
  # cannot authenticate anybody at all: pam_start fails, every password is
  # refused whatever you type, and the only way in is another VT.
  #
  # `enableGnomeKeyring` is what unlocks the login keyring with the password
  # you just typed. greetd has its own PAM stack, so it is asked for here. ../features/vpn/home.nix
  # stores credentials in that keyring, and without this it prompts on first
  # use every boot.
  security.pam.services.greetd = {
    enableGnomeKeyring = true;
  };
}
