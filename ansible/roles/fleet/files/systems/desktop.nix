# Graphical desktop: COSMIC session and greetd/tuigreet login. Per-user settings live in ../users/default.nix.
{
  config,
  lib,
  pkgs,
  ...
}: {
  # COSMIC Wayland session (includes Xwayland, portals, dconf, gnome-keyring, polkit).
  services.desktopManager.cosmic.enable = true;

  # Keep-awake panel applet (add to panel in COSMIC Settings).
  environment.systemPackages = [pkgs.cosmic-ext-applet-caffeine];

  # Terminal greeter on a VT; remembers last user/session and loads Wayland sessions from displayManager.
  services.greetd = {
    enable = true;
    settings.default_session = {
      command = lib.concatStringsSep " " [
        "${pkgs.tuigreet}/bin/tuigreet"
        "--time"
        "--remember"
        "--remember-user-session"
        "--sessions ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
        # Omit --greeting because greetd does not shell-unquote arguments.
      ];
      # Unprivileged greeter account.
      user = "greeter";
    };
  };

  # Keep kernel boot messages off the greeter VT.
  boot.kernelParams = ["quiet"];
  boot.consoleLogLevel = 0;

  # Console and greeter keyboard layout (matches COSMIC).
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # PAM service for greetd; unlock gnome-keyring on login for ../features/vpn/home.nix.
  security.pam.services.greetd = {
    enableGnomeKeyring = true;
  };
}
