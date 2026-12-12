# THE COMPOSER. Hand-written, and the only place the fleet's assembly rules
# live.
#
# ./hosts/<name>.nix is one GENERATED target per host, written by
# ../tasks/compose/ out of the fleet's YAML. Each one carries just its own
# host: that host's systems, its accounts, the capability bodies it was granted
# and nothing else. It hands them to `host` below, which puts them in the one
# order that matters and returns the module list ./flake.nix builds.
#
# WHY THE SPLIT IS HERE. A generated file should hold data, not rules. The file
# this replaced held both: 409 lines of Nix, of which the same three helpers,
# the same module order and the same bus shape were re-emitted on every run,
# byte for byte, for every host. Those are rules. They are hand-written now,
# once, and `git diff` on a host shows only what changed about that host.
#
# This file gets NO fleet-wide data. It never sees the unit tables, the
# capability list or the other hosts. It cannot: the YAML they are authored in
# sits outside this flake's source, and a host target is complete on its own.
#
# What stays here besides the rules is this flake's own LAYOUT: ./fleet-options.nix,
# ./nixpkgs-config.nix and ./users are slots every host fills the same way, so
# a generated file repeating them would be three more lines that can only ever
# be identical.
{
  lib,
  inputs,
}: let
  # Where a capability is authored. It reaches the module system as `_file`, so
  # an evaluation error names the file that granted the thing rather than this
  # one.
  capabilitiesFile = "ansible/roles/fleet/meta/capabilities.yml";
in rec {
  # An `extraHomeModules` or `extraModules` entry is a DOTTED ATTRIBUTE PATH
  # into the root flake's `inputs`, like "nvf.homeModules.default". It is a
  # string because YAML cannot hold `inputs.nvf.homeModules.default` itself. We
  # resolve it here and name both the unit and the key that wrote it.
  # `lib.getAttrFromPath` on its own says only "attribute 'homeModule'
  # missing", which names neither who asked nor the file that asked.
  resolveInput = kind: name: key: path: let
    parts = lib.splitString "." path;
  in
    if lib.hasAttrByPath parts inputs
    then lib.getAttrFromPath parts inputs
    else
      throw ("fleet: ${kind}/${name}: ${key} entry '${path}' does not resolve "
        + "against the root flake's inputs. It is a DOT-SEPARATED ATTRIBUTE "
        + "PATH into `inputs`, authored in "
        + "ansible/roles/fleet/meta/units.yml under ${kind}.${name}.${key}. "
        + "Top-level inputs: ${lib.concatStringsSep ", " (lib.attrNames inputs)}.");

  # Force a module list far enough to prove it RESOLVED, without putting a
  # module into the export.
  #
  # It has to force each element, and the obvious test does not. MEASURED:
  # `(map (x: throw "boom") [1]) != []` evaluates to `true`. Nix compares list
  # LENGTHS first and never looks at the elements. So an "is it empty" test
  # forces the list's shape and leaves every `resolveInput` thunk untouched,
  # which is the hole, not the fix. `lib.all` forces each result of the
  # predicate, and each result seq's its own element.
  #
  # Shallow on purpose: `builtins.seq`, not `deepSeq`. The resolved values are
  # a path (disko.nixosModules.disko) and a lambda (nvf.homeModules.default).
  # deepSeq would walk a whole nixpkgs module attrset for no extra coverage,
  # and a lambda cannot be walked at all.
  modulesResolve = modules: lib.all (m: builtins.seq m true) modules;

  # The kernel line, by name. The mapping stays in Nix because the values are
  # nixpkgs attributes. A host target carries the NAME, from its role. A name
  # no kernel answers to is an error here, and also in `fleet.kernel`'s enum in
  # ./fleet-options.nix.
  kernelPackagesFor = pkgs: {
    zen = pkgs.linuxPackages_zen;
    lts = pkgs.linuxPackages;
    latest = pkgs.linuxPackages_latest;
  };

  # ONE HOST, composed.
  #
  # POSITION MATTERS in the list this returns. List-valued NixOS options merge
  # in module order, so every entry sits where it does on purpose. First the
  # role's systems, in the role's order. Then the host's own tier-0 hardware.
  # Then partitioning, for a host being installed. Then the fleet's own slots.
  # Then the bus, the derived values, the roster, and one module per account.
  #
  # `systems` arrives already in that order, hardware and disk included,
  # because which systems a host gets and in what order is data. Each entry is
  # `{module, extraModules}`: the resolved inputs go FIRST, so a system that
  # brings a flake input (systems/disk brings disko) is imported before the
  # module that uses it.
  host = {
    name,
    role,
    hardwareSource,
    system,
    stateVersion,
    kernel,
    zram,
    timeZone,
    backgroundUnits,
    systems,
    diskArgs ? null,
    grants,
    accounts,
  }: let
    # This host's own target file, named for `_file`. An error in a value
    # derived below should send the reader to the generated file that carried
    # it, not to this one.
    selfFile = "ansible/roles/fleet/files/hosts/${name}.nix";
  in {
    modules =
      lib.concatMap (s: s.extraModules ++ [s.module]) systems
      # Partitioning, only for a host that declares a disk. A machine that is
      # already installed never evaluates disko, so a rebuild cannot
      # repartition it.
      ++ lib.optional (diskArgs != null) {_module.args.disk = diskArgs;}
      ++ [
        # The options tier 1 READS, and the bus and the derived module WRITE.
        ./fleet-options.nix

        # ./systems/base.nix reads this. We hand it over instead of letting
        # base.nix import it, so ./nixpkgs-config.nix stays exactly one copy
        # with two readers: ./flake.nix for its own `pkgs`, and the host
        # through this argument.
        {
          _module.args = {
            nixpkgsConfig = import ./nixpkgs-config.nix;
          };
        }

        # THE CAPABILITY BUS: exactly the capabilities something on this host
        # asked for, grown from their requesters. No tier has an option it
        # could use to grant anything else, and a grant with no requester is
        # not here at all.
        #
        # This is one parent module whose `imports` hold one submodule per
        # capability. That SHAPE is not just for looks. The nesting decides
        # where each capability's definitions land in module order, so
        # flattening it moves them. Measured:
        # `users.users.gen.extraGroups` is ["networkmanager" "wheel"
        # "gamemode"] with the nesting, and ["gamemode" "networkmanager"
        # "wheel"] without it.
        #
        # Each body goes under `config`, not into `imports`, because it may
        # return `lib.mkMerge` or `mkIf`. Those are VALUES, not modules, and
        # handing one to `imports` fails with "Expected a module, but found a
        # value of type merge".
        {
          _file = capabilitiesFile;
          imports =
            map (g: {
              _file = "${capabilitiesFile}#${g.capability}";
              config = g.body {
                inherit (g) requesters accounts;
              };
            })
            grants;
        }

        # Values that flow downward: tier 1 reads these and never writes them.
        # Every value here follows from the hand-written data, which is why
        # none of them is an option a host may set.
        ({pkgs, ...}: {
          _file = "${selfFile}#derived";
          config = {
            nixpkgs.hostPlatform = lib.mkDefault system;
            fleet = {
              inherit kernel stateVersion zram timeZone backgroundUnits;
              hostName = name;
            };
            boot.kernelPackages = (kernelPackagesFor pkgs).${kernel};
          };
        })

        # Tier 5 reaches an account only through the roster. A feature's module
        # is imported into the home-manager config of the accounts that turned
        # it on, and nowhere else.
        {
          _file = "${selfFile}#roster";
          config.home-manager.users =
            lib.mapAttrs (_: a: {
              imports = a.homeImports;

              # The same release as the system. One value, so the two cannot
              # drift apart.
              home.stateVersion = stateVersion;
            })
            accounts;
        }

        # Tier 3: the home-manager settings every account gets.
        ./users
      ]
      # Tier 4: one module per account, in name order. An attrset gives that
      # order for free, which is also the order Nix walked the roster above in.
      ++ map (a: a.module) (lib.attrValues accounts);

    # Plain data for tools outside Nix. ../tasks/graph/ reads it instead of
    # parsing .nix, because the only reliable reader of Nix is Nix, and
    # ../tasks/check.yml publishes it as the `fleet` fact that the switch,
    # health and install task files use. So its SHAPE is an interface.
    export = {
      inherit role kernel stateVersion hardwareSource;
      hasDisk = diskArgs != null;
      diskDevice =
        if diskArgs == null
        then null
        else diskArgs.device;
      accounts = lib.mapAttrs (_: a: {inherit (a) features requires;}) accounts;

      # Every system this host is built from, forced far enough to prove its
      # `extraModules` resolved and its module file parses. Measured:
      # miscopying units.yml's `disko.nixosModules.disko` as
      # `disko.nixosModule.TYPO` left the gate green AND rebuilt the baseline
      # closure hash exactly, because nothing in the closure forced it. The
      # gate already evaluates this export, so forcing it here is free.
      #
      # `lib.seq` keeps the exported SHAPE a plain attrset. A module cannot be
      # serialised: a path and a lambda both land here, and a lambda cannot go
      # through `--json`.
      systems = map (s:
        lib.seq (import s.module)
        (lib.seq (modulesResolve s.extraModules) (baseNameOf s.module)))
      systems;

      # The same forcing for the features this host's accounts turned on,
      # through the roster imports they resolved to.
      features =
        lib.mapAttrs (_: a: lib.seq (modulesResolve a.homeImports) (builtins.length a.homeImports))
        accounts;
    };
  };
}
