# Chat clients (per-user home-manager module).
{pkgs, ...}: {
  home.packages = [
    # Unfree (allowUnfree is set in ../../flake.nix via ../../systems/base.nix). Update via `nix flake update nixpkgs`.
    pkgs.discord

    # Pairs with the phone app via QR code on first run.
    pkgs.signal-desktop
  ];
}
