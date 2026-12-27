# Chat clients (per-user home-manager module).
{pkgs, ...}: {
  home.packages = with pkgs; [
    # Unfree (allowUnfree in ../../systems/base.nix). Update via `nix flake update nixpkgs`.
    discord

    # Pairs with the phone app via QR code on first run.
    signal-desktop
  ];
}
