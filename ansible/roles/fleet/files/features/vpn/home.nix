# Proton VPN desktop app (per-user; needs `networkmanager` group to avoid polkit prompts).
{pkgs, ...}: {
  home.packages = [
    # Uses gnome-keyring (unlocked by ../../systems/desktop.nix) over D-Bus.
    pkgs.protonvpn-gui
  ];
}
