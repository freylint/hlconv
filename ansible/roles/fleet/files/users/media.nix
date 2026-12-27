# User 'media': a kiosk-style account with no password and only Firefox.
_: {
  users.users."media" = {
    isNormalUser = true;
    description = "media";
    # Empty hash lets the user log in with Enter (no password).
    hashedPassword = "";
    extraGroups = [];
  };

  # Uses shared ./default.nix settings and system Firefox from ../systems/base.nix;
  # per-account feature imports (like vpn) live in ../hosts/nixos.nix.
  home-manager.users."media" = {};
}
