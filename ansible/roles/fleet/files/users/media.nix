# User 'media': a kiosk-style account with no password and only Firefox.
_: {
  users.users."media" = {
    isNormalUser = true;
    description = "media";
    # An empty hash means you log in by pressing Enter. No password is set.
    hashedPassword = "";
    extraGroups = [];
  };

  # This file sets nothing that belongs to this account alone. The shared
  # home-manager module in ./default.nix carries the whole niri session, which
  # is the compositor config, the bar, the launcher, notifications, the lock
  # screen and the theme, plus stateVersion. Firefox comes from
  # programs.firefox in ../systems/base.nix, which puts it in the system
  # profile for every account. A per-user pkgs.firefox here would hide that one
  # behind an unwrapped copy, so no uBlock, no Bitwarden, and none of the memory
  # preferences set there.
  #
  # The `vpn` feature is the one exception, and even that is not declared in
  # this file. The account turns it on in
  # ../../../../inventory/host_vars/nixos.yml, and the composer imports
  # ../features/vpn/home.nix into this user. So the one package it has beyond
  # the system profile is still declared where every other account's features
  # are.
  home-manager.users."media" = {};
}
