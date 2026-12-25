# The home-manager settings every account on every host gets.
#
# Accounts are declared per host in ../hosts/<name>.nix, which imports this
# file and then one module per account. This file holds only what they share.
# Optional per-account features are plain home-manager modules, listed in
# `home-manager.users.<name>.imports` by the host.
#
# The session itself is COSMIC, from ../systems/desktop.nix. It brings its own
# panel, launcher, notifications and lock screen, so what is here is the
# cross-desktop settings a session does not own: the GTK and Qt theming, the
# cursor, the font and the terminal.
#
# These live here rather than in a feature because a feature is optional per
# account (see ../features/), and every account needs them.
{
  inputs,
  pkgs,
  lib,
  ...
}: let
  # Two colours of Breeze Dark, the palette this fleet looks like.
  # ../features/dev/home.nix holds the whole palette, and these are the same
  # two values.
  breeze = {
    view = "#1b1e20";
    text = "#fcfcfc";
  };

  # The one font this fleet installs, from `fonts.packages` in
  # ../systems/base.nix. It is named once here because four programs below want
  # it written three different ways.
  font = "JetBrainsMono Nerd Font";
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
      # The terminal. foot is a Wayland-only terminal with no toolkit behind
      # it, which is most of why it starts in under ten milliseconds.
      programs.foot = {
        enable = true;
        settings = {
          main = {
            font = "${font}:size=11";
            pad = "4x4";
          };
          # The Breeze ANSI palette, written foot's way: six hex digits and no
          # leading hash.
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

      # GTK, which the portals, the file chooser and several apps use.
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

      # Qt apps, anything with a Qt UI, have no platform theme of their own
      # under COSMIC. "gtk3" points them at the GTK theme above, so one palette
      # covers both toolkits.
      qt = {
        enable = true;
        platformTheme.name = "gtk3";
      };

      # The cursor, for GTK, Qt and the XWayland clients.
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
