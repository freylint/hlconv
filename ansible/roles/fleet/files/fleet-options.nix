# The options the tier-1 modules read, and the bus or the composer writes.
#
# This file is hand-written Nix, not generated. It declares an interface of
# options. ./systems/base.nix and ./systems/tweaks.nix read them, and
# ./composed.nix and the capability bus inside it write them. The file used to
# sit next to the composer in a fleet/ directory that no longer exists. The
# composer dissolved into ../tasks/compose/ and ../templates/composed.nix.j2,
# and this file stayed, because declaring an option is not composition.
#
# These options let ./systems/base.nix and ./systems/tweaks.nix stop naming
# lower tiers. Each one replaces something that used to be hard-coded:
#
#   fleet.kernel                 <- boot.kernelPackages, picked in tweaks.nix
#   fleet.backgroundUnits        <- a hand-kept glob list in tweaks.nix
#   services.fleet.autologinUser <- the literal `user=gen` in base.nix
#
# A feature or an account can write none of them. A feature's whole option
# universe is `units`, `requires` and `extraHomeModules`, and nothing else.
{lib, ...}: {
  options.fleet = {
    hostName = lib.mkOption {
      type = lib.types.str;
      description = ''
        This host's name. The composer writes it from the host's own entry in
        the fleet's hand-written data
        (../../../inventory/host_vars/<name>.yml), and ./systems/base.nix
        reads it.

        It used to be `networking.hostName = "nixos"` in a module evaluated
        for every host in the fleet. That is the clearest case there is of a
        host's identity sitting in the wrong tier: machine #2 would have had
        to fork the file.
      '';
    };

    stateVersion = lib.mkOption {
      type = lib.types.str;
      description = ''
        The NixOS release this host was first installed with. This is per
        host, never fleet-wide. A machine installed next year starts at next
        year's release.

        The composer feeds the same value to home-manager's
        `home.stateVersion`. ./users/default.nix used to keep those two in
        step by hand, with a comment.
      '';
    };

    timeZone = lib.mkOption {
      type = lib.types.str;
      description = ''
        A tzdata zone. This is fleet policy (`fleet_policy.timeZone`, written
        in ../../../inventory/group_vars/all.yml), and a host cannot override
        it. A fleet usually shares one zone, and the override that allowed for
        the exception was removed because no host used it.
      '';
    };

    zram = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Compressed swap in RAM. This is per host. The measurement that backs
        it up in ./systems/base.nix came from this desktop, and a builder with
        real swap does not want it.
      '';
    };

    kernel = lib.mkOption {
      type = lib.types.enum ["zen" "lts" "latest"];
      description = ''
        The kernel line for this host. The host's role picks it (`roles:` in
        ../meta/units.yml, under `kernel`; ./roles/<role>.nix is a plain file
        and holds no data). A host cannot set this. The composer writes it.
      '';
    };

    backgroundUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        Units that are never the thing being played. They are given less
        weight for as long as a game runs. This is the tier-1 list in the
        host's role (`roles:` in ../meta/units.yml, under `backgroundUnits`)
        plus the units declared by the features turned on for this host, all
        sorted.

        It is derived, so deleting a feature takes its units with it. What
        came before this option was a plain list in ./systems/tweaks.nix. When
        the Claude Code remote-control feature was deleted, its entry stayed
        behind and quietly did nothing.
      '';
    };
  };

  options.services.fleet.autologinUser = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = ''
      The account SDDM may log in on its own, if that account was the last to
      log in successfully. The `autologin` capability writes it, and that
      capability's body is written in
      ansible/roles/fleet/meta/capabilities.yml. It is set only when exactly
      one account asked for it. The compiler checks that "exactly one" now,
      instead of a NixOS assertion. The compiler knows the requesters, so a
      second one fails the gate rather than the rebuild.
    '';
  };
}
