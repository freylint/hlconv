# User 'gen': the system account plus its home-manager config.
#
# Tier 4, and bounded. The features it runs and the capabilities it asks for
# are declared in ../../../../inventory/host_vars/nixos.yml. The bus grants
# anything a capability owns, so this file does not.
{
  pkgs,
  lib,
  ...
}: {
  users.users."gen" = {
    isNormalUser = true;
    description = "gen";
    # No "gamemode" here. That group belongs to the `gamemode` capability,
    # which is granted to the accounts that turned on the `gaming` feature
    # (../features/gaming/home.nix), so the daemon and its group cannot come
    # apart. For why being in the group matters, and what broke without it,
    # see ../../meta/capabilities.yml.
    extraGroups = ["networkmanager" "wheel"];

    # No `linger` here either. It is the `linger` capability, asked for in
    # ../../../../inventory/host_vars/nixos.yml, so removing the last thing
    # that needs it removes the grant. It used to be set here for a Claude Code
    # remote-control service that was deleted, and it outlived that service
    # with nobody noticing (see ../../meta/capabilities.yml).

    # The first password hash, written by install.sh, whose HASH_PATH has to
    # match this. With mutableUsers = true, this fills in /etc/shadow only when
    # the account is created. After that, a `passwd` change sticks and this
    # file is ignored.
    hashedPasswordFile = "/etc/secrets/gen.hash";
  };

  # No passwordless sudo here. That would be tier-1 privilege policy written in
  # a tier-4 file. It is the `sudo_nopasswd` capability, asked for in
  # ../../../../inventory/host_vars/nixos.yml. For what that opens up, see
  # ../../meta/capabilities.yml.

  # No `imports` here. Which features this account runs is declared in
  # ../../../../inventory/host_vars/nixos.yml, and the composer hands them
  # over, so turning a feature on is one word in the host file. A feature that
  # needs a module from an input it does not own, like nvf, names it as a
  # dotted path in ../../meta/units.yml and the composer resolves it. That is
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

    # For this user only: blank the display after 10 idle minutes, and never
    # lock it. That overrides the shared swayidle timeouts in ./default.nix,
    # which lock at ten minutes and blank at eleven. It is the same choice this
    # account made under Plasma, where it meant kscreenlocker's autoLock off
    # and powerdevil's turnOffDisplay at 600 seconds. One program does both
    # jobs now.
    #
    # mkForce goes on the whole list, not on one entry. `timeouts` holds a
    # list, and list options merge, so a timeout added here would blank the
    # screen and leave the shared lock in place, which is the opposite of what
    # this override is for.
    services.swayidle.timeouts = lib.mkForce [
      {
        timeout = 600;
        command = "${lib.getExe pkgs.niri} msg action power-off-monitors";
      }
    ];

    # The other half of "never lock". ./default.nix also locks before the
    # machine suspends, which is what Plasma's lockOnResume did. The `lock`
    # event it sets is left alone on purpose. That one fires only because
    # something asked logind to lock the session, which here means this account
    # pressed Mod+Alt+L.
    services.swayidle.events.before-sleep = lib.mkForce null;

    home.packages = with pkgs; [
      kdePackages.kate
    ];
  };
}
