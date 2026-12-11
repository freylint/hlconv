# VPN: the Proton VPN desktop app. This is a home-manager module, imported per
# account. An account that should not be able to re-route the whole machine's
# traffic simply does not list the feature.
#
# There is no machine-wide half here, and none in ../../systems/base.nix
# either. The app drives NetworkManager, which is already enabled there, over
# D-Bus. What it needs beyond that is permission, not a package.
# NetworkManager's polkit rule says yes only for
# `subject.isInGroup("networkmanager")` (see nixpkgs
# nixos/modules/services/networking/networkmanager.nix). So without that group,
# every connect pops up a password prompt, and an account with an empty
# password, like ../../users/media.nix, cannot answer one. No home-manager
# module can put an account in a group. That is what the `networkmanager`
# capability in ../../../meta/capabilities.yml is for. This feature asks for it
# in ../../../meta/units.yml, and tier 1 grants it to whoever turned the
# feature on.
{pkgs, ...}: {
  home.packages = [
    # This is GPL3 and in nixpkgs, so it needs no allowUnfree entry, unlike
    # ../communications/home.nix. The attribute is `protonvpn-gui`. The
    # derivation it points at is named proton-vpn, and its one binary is
    # `protonvpn-app`.
    #
    # It needs nothing added. Its wrapper already carries NetworkManager's
    # typelib on GI_TYPELIB_PATH, so the app finds the NM GObject namespace on
    # its own.
    #
    # Credentials go into a keyring over D-Bus, through python-keyring, with
    # both the Secret Service and KWallet backends in the closure. The session
    # runs niri, not Plasma, so the backend that answers is gnome-keyring.
    # Niri's own NixOS module turns that on, and ../../systems/desktop.nix
    # enables the module partly for this reason. It asks you to create a
    # keyring on first sign-in, which is a runtime step this module cannot do
    # for you.
    pkgs.protonvpn-gui
  ];
}
