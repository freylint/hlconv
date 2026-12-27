# User 'gen': system account and home-manager config.
_: {
  users.users."gen" = {
    isNormalUser = true;
    description = "gen";
    # `gamemode` group is granted by ../hosts/nixos.nix when gaming is enabled.
    extraGroups = ["networkmanager" "wheel"];

    # Initial password hash written by install.sh (ignored after `passwd` changes).
    hashedPasswordFile = "/etc/secrets/gen.hash";
  };

  home-manager.users."gen" = {
    # Git identity; `package = null` reuses system git from ../systems/base.nix.
    programs.git = {
      enable = true;
      package = null;
      settings.user = {
        name = "gen";
        email = "admin@lmpriestley.com";
      };
    };
    # Idle and screen-lock settings are managed in COSMIC Settings, not here.
  };
}
