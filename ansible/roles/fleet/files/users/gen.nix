# User 'gen': the system account plus its home-manager config.
#
# Tier 4, and bounded. The features it runs and the capabilities it asks for
# are declared in ../../../../inventory/host_vars/nixos.yml. The bus grants
# anything a capability owns, so this file does not.
_: {
  users.users."gen" = {
    isNormalUser = true;
    description = "gen";
    # No "gamemode" here. That group belongs to the `gamemode` capability,
    # which is granted to the accounts that turned on the `gaming` feature
    # (../features/gaming/home.nix), so the daemon and its group cannot come
    # apart. For why being in the group matters, and what broke without it,
    # see the capabilities YAML.
    extraGroups = ["networkmanager" "wheel"];

    # No `linger` here either. It is the `linger` capability, asked for in
    # ../../../../inventory/host_vars/nixos.yml, so removing the last thing
    # that needs it removes the grant. It used to be set here for a Claude Code
    # remote-control service that was deleted, and it outlived that service
    # with nobody noticing (see the capabilities YAML).

    # The first password hash, written by install.sh, whose HASH_PATH has to
    # match this. With mutableUsers = true, this fills in /etc/shadow only when
    # the account is created. After that, a `passwd` change sticks and this
    # file is ignored.
    hashedPasswordFile = "/etc/secrets/gen.hash";
  };

  # No passwordless sudo here. That would be tier-1 privilege policy written in
  # a tier-4 file. It is the `sudo_nopasswd` capability, asked for in
  # ../../../../inventory/host_vars/nixos.yml. For what that opens up, see
  # the capabilities YAML.

  # No `imports` here. Which features this account runs is declared in
  # ../../../../inventory/host_vars/nixos.yml, and the composer hands them
  # over, so turning a feature on is one word in the host file. A feature that
  # needs a module from an input it does not own, like nvf, names it as a
  # dotted path in the fleet's units YAML and the composer resolves it. That is
  # why this file needs no `inputs`.
  home-manager.users."gen" = {
    # The git identity, matching the "gen <admin@lmpriestley.com>" that every
    # commit in this flake's history is already signed with. `git commit` failed
    # with "Author identity unknown" until this was set.
    #
    # package = null stops this adding a second copy of git. home-manager
    # writes ~/.config/git/config and installs nothing, so the one git in
    # environment.systemPackages (../systems/base.nix) serves every account.
    #
    # This uses `settings.user.*`, not `userName` and `userEmail`. home-manager
    # renamed those, and every evaluation printed two warnings: on `nix eval`,
    # on every gate run, on every deploy. A rename warning that never goes away
    # teaches you to read past warnings.
    programs.git = {
      enable = true;
      package = null;
      settings.user = {
        name = "gen";
        email = "admin@lmpriestley.com";
      };
    };
    # No idle or lock overrides here. COSMIC owns the idle and lock settings,
    # and they are set per account in COSMIC Settings, not in this file. The
    # old "never lock, blank the screen at ten minutes" choice is NOT carried
    # over. The session uses its defaults until it is set again in the GUI.
    # Saying so because a silently restored lock screen is exactly the
    # surprise that choice existed to prevent.
  };
}
