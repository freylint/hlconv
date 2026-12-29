# Shared home-manager settings for every account (theming, cursor, font, foot).
{
  inputs,
  pkgs,
  lib,
  ...
}: let
  # Breeze Dark colours (matches ../features/dev/home.nix).
  breeze = {
    view = "#1b1e20";
    text = "#fcfcfc";
  };

  # Shared font from ../systems/base.nix.
  font = "JetBrainsMono Nerd Font";
in {
  home-manager = {
    # Reuse the system nixpkgs and install via users.users.*.packages.
    useGlobalPkgs = true;
    useUserPackages = true;

    # Back up colliding dotfiles instead of aborting activation.
    backupFileExtension = "backup";

    # Pass `inputs` to per-account home-manager modules.
    extraSpecialArgs = {inherit inputs;};

    sharedModules = [
      {
        # Fast Wayland-only terminal.
        programs.foot = {
          enable = true;
          settings = {
            main = {
              font = "${font}:size=11";
              pad = "4x4";
            };
            # Breeze ANSI palette (six hex digits, no leading `#`).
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

        # GTK theme (portals, file chooser, GTK apps).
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

        # GTK 4 apps check the portal colour-scheme instead of gtk.theme.name.
        dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";

        # Route Qt apps through the GTK3 platform theme so one palette covers both.
        qt = {
          enable = true;
          platformTheme.name = "gtk3";
        };

        # Cursor theme for GTK, Qt, and XWayland.
        home.pointerCursor = {
          enable = true;
          name = "Adwaita";
          package = pkgs.adwaita-icon-theme;
          size = 24;
          gtk.enable = true;
        };

        home.packages = [
          # Wayland clipboard helper for terminal and desktop apps.
          pkgs.wl-clipboard
          # `notify-send` for scripts and notification checks.
          pkgs.libnotify
        ];
      }
    ];
  };
}
