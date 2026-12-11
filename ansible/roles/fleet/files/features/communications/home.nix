# Communications: chat clients. This is a home-manager module, imported by the
# users who want them, which keeps them off accounts like 'media'. Unlike
# ../gaming/home.nix it has no machine-wide half. Both clients are ordinary
# desktop apps, so nothing here needs an option in ../../systems/base.nix.
{pkgs, ...}: {
  home.packages = with pkgs; [
    # Unfree. allowUnfree is set in ../../systems/base.nix.
    #
    # Discord nags you to update when its servers move ahead of the nixpkgs
    # pin, and its own updater cannot patch a read-only store path. The fix is
    # to update the flake with `nix flake update nixpkgs`, not to click the
    # prompt.
    discord

    # This links to a phone number, not to an account on this machine. On
    # first run, expect to pair it by scanning a QR code from the phone
    # app.
    signal-desktop
  ];
}
