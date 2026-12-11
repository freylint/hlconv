# GENERATED FILE -- do not edit.
#
# THE COMPOSER, as the compiler worked it out.
#
# ../../../compile_manifest.py writes this out of the fleet's hand-written
# data: ../meta/units.yml, ../meta/capabilities.yml,
# ../../../inventory/group_vars/all.yml, and one
# ../../../inventory/host_vars/<name>.yml per host. The fleet role's `check`
# operation runs it, and `check` runs BEFORE the gate stages the work tree. So
# what gets evaluated and deployed is always what was just compiled. Edit those
# files. An edit here is wiped on the next `fleet check`.
#
# WHY THIS IS GENERATED AND NOT HAND-WRITTEN. The whole fleet is static data,
# so the composition can be worked out once, at compile time, instead of on
# every evaluation. `modulesByHost` below IS the module list, in order, and the
# capability bus is already spread over the requesters each grant came from. To
# see what a change in the YAML did to a machine, you diff this file. The
# arrangement keeps three ideas:
#
#   - a capability bus: no tier names another, and a grant is DERIVED from its
#     requesters, so it cannot outlive them. A capability nobody asks for shows
#     up nowhere below
#   - fleet-level settings (`fleet_policy`, written in
#     ../../../inventory/group_vars/all.yml): a rule that must hold everywhere
#     is a setting of the fleet, so a host has no option it could use to drift
#   - one small file per host and per feature, which is the cheapest thing to
#     change and the only layout that still works with a hundred hosts
#
# WHAT IS GONE, plainly: the tier guard. It asserted that a capability-owned
# option was set only by the file allowed to own it. It used Nix's own
# `definitionsWithLocations` to trace a definition back to a file. Nothing
# outside Nix can do that, so the guard did not survive the move and has no
# replacement. Writing `hardware.graphics.enable32Bit` straight into a tier-1
# module is no longer an error. It is just not how the fleet does it.
#
# Ansible composes this. See ../tasks/, and ../../../check_graph.py for the
# checks that cross the boundary.
{
  lib,
  inputs,
}: let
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
  # nixpkgs attributes. The compiler resolves the NAME, from the host's role. A
  # name no kernel answers to is an error here, and also in `fleet.kernel`'s
  # enum in ./fleet-options.nix.
  kernelPackagesFor = pkgs: {
    zen = pkgs.linuxPackages_zen;
    lts = pkgs.linuxPackages;
    latest = pkgs.linuxPackages_latest;
  };

  # A FEATURE flake declares ONLY what is still its to declare: `module`. That
  # is the one piece YAML cannot hold, a path to Nix inside that flake (its
  # home.nix). A feature is the only kind still wearing a flake, and this is
  # the only thing that reads a unit flake's output. A system and a role are
  # one plain .nix file under this flake's own root, imported by path below.
  #
  # Say somebody moves a key to the YAML and leaves a copy behind in a
  # flake.nix. We must not quietly ignore that copy, because then it reads as
  # live when it is dead. We must not quietly merge it either, because then it
  # reads as the real source when the YAML is. The data has exactly one author.
  # Two authors would drift with nothing able to notice.
  #
  # Today `kind` is always "features" and `allowed` is always ["module"]. The
  # one caller that passed anything else was the roles loop, and a role is a
  # path now. The parameters stay because the THROW is the part that matters,
  # and a second feature output key is what it is here to catch.
  unitOutput = kind: name: allowed: out: let
    stale = lib.subtractLists allowed (lib.attrNames out);
  in
    lib.throwIf (stale != [])
    ("fleet: ${kind}/${name}/flake.nix declares "
      + "${lib.concatStringsSep ", " stale}, which is authored in "
      + "ansible/roles/fleet/meta/units.yml under ${kind}.${name}.")
    out;

  # Each feature's module, from its own flake's `fleetFeature`.
  featureModules = {
    ai =
      (unitOutput "features" "ai" ["module"]
        (inputs.feature-ai.fleetFeature {inherit inputs;}))
      .module;
    claude-code =
      (unitOutput "features" "claude-code" ["module"]
        (inputs.feature-claude-code.fleetFeature {inherit inputs;}))
      .module;
    communications =
      (unitOutput "features" "communications" ["module"]
        (inputs.feature-communications.fleetFeature {inherit inputs;}))
      .module;
    dev =
      (unitOutput "features" "dev" ["module"]
        (inputs.feature-dev.fleetFeature {inherit inputs;}))
      .module;
    gaming =
      (unitOutput "features" "gaming" ["module"]
        (inputs.feature-gaming.fleetFeature {inherit inputs;}))
      .module;
    nvf =
      (unitOutput "features" "nvf" ["module"]
        (inputs.feature-nvf.fleetFeature {inherit inputs;}))
      .module;
    openclaw =
      (unitOutput "features" "openclaw" ["module"]
        (inputs.feature-openclaw.fleetFeature {inherit inputs;}))
      .module;
    vpn =
      (unitOutput "features" "vpn" ["module"]
        (inputs.feature-vpn.fleetFeature {inherit inputs;}))
      .module;
  };

  roleOutputs = {
    desktop = import ./roles/desktop.nix;
  };

  # Resolved against the root flake's inputs, and kept as a named
  # attribute so `export` below can force every one of them. That
  # includes a unit no host uses, which nothing else would force.
  systemExtraModules = {
    base = [];
    desktop = [];
    disk = [(resolveInput "systems" "disk" "extraModules" "disko.nixosModules.disko")];
    hardware-nixos = [];
    tweaks = [];
  };

  featureExtraHomeModules = {
    ai = [];
    claude-code = [];
    communications = [];
    dev = [];
    gaming = [];
    nvf = [(resolveInput "features" "nvf" "extraHomeModules" "nvf.homeModules.default")];
    openclaw = [];
    vpn = [];
  };

  # THE CAPABILITY BUS, the bodies half. Each capability's `config:` snippet
  # from ../meta/capabilities.yml, pasted word for word. A snippet is a
  # function of `{requesters, accounts, ...}`, so a grant comes from its
  # requesters and from nothing else. It is applied below, in `modulesByHost`,
  # to the requesters the compiler worked out.
  capApply = {
    autologin = {requesters, ...}: {
      services.fleet.autologinUser = lib.head (lib.sort (a: b: a < b) requesters);
    };

    gamemode = {accounts, ...}:
      lib.mkMerge (
        [{programs.gamemode.enable = true;}]
        ++ map (u: {users.users.${u}.extraGroups = ["gamemode"];}) accounts
      );

    graphics_32bit = _: {hardware.graphics.enable32Bit = true;};

    linger = {accounts, ...}:
      lib.mkMerge (map (u: {users.users.${u}.linger = true;}) accounts);

    networkmanager = {accounts, ...}:
      lib.mkMerge (
        map (u: {users.users.${u}.extraGroups = ["networkmanager"];}) accounts
      );

    sudo_nopasswd = {requesters, ...}: {
      security.sudo.extraRules = [
        {
          users = lib.sort (a: b: a < b) requesters;
          commands = [
            {
              command = "ALL";
              options = ["NOPASSWD"];
            }
          ];
        }
      ];
    };
  };

  # THE MODULE LIST, per host. This is the composition.
  modulesByHost = {
    nixos = [
      # Tier 1, from the role: the systems it names, in its own order.
      ./systems/base.nix
      ./systems/desktop.nix
      ./systems/tweaks.nix

      # Tier 0: a hand-written module for this machine's own devices. A
      # host that is only ever installed fresh has none, and gets its
      # filesystems from disko instead.
      ./systems/hardware-nixos.nix

      # The options tier 1 READS, and the bus and this file WRITE.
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
      {
        _file = "ansible/roles/fleet/meta/capabilities.yml";
        imports = [
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#sudo_nopasswd";
            config = capApply.sudo_nopasswd {
              requesters = ["gen"];
              accounts = ["gen"];
            };
          }
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#linger";
            config = capApply.linger {
              requesters = ["gen" "openclaw"];
              accounts = ["gen"];
            };
          }
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#autologin";
            config = capApply.autologin {
              requesters = ["gen"];
              accounts = ["gen"];
            };
          }
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#graphics_32bit";
            config = capApply.graphics_32bit {
              requesters = ["gaming"];
              accounts = ["gen"];
            };
          }
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#gamemode";
            config = capApply.gamemode {
              requesters = ["gaming"];
              accounts = ["gen"];
            };
          }
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#networkmanager";
            config = capApply.networkmanager {
              requesters = ["vpn"];
              accounts = ["gen" "media"];
            };
          }
        ];
      }

      # Values that flow downward: tier 1 reads these and never writes
      # them. Every value here follows from the hand-written data, which is
      # why none of them is an option a host may set.
      ({pkgs, ...}: {
        _file = "ansible/roles/fleet/files/composed.nix#derived-nixos";
        config = {
          nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
          fleet = {
            kernel = "zen";
            hostName = "nixos";
            stateVersion = "26.05";
            zram = true;

            # Fleet-wide. A host cannot override it.
            timeZone = "America/New_York";

            # The role's tier-1 units plus the units of every feature that
            # is on, sorted. Derived, so deleting a feature takes its units
            # with it.
            backgroundUnits = ["app-Deadlock*" "app-code@*.service" "app-firefox@*.service" "dbus-*-org.freedesktop.Notifications@0.service" "openclaw.service" "waybar.service"];
          };
          boot.kernelPackages = (kernelPackagesFor pkgs).zen;
        };
      })

      # Tier 5 reaches an account only through the roster. A feature's
      # module is imported into the home-manager config of the accounts that
      # turned it on, and nowhere else.
      {
        _file = "ansible/roles/fleet/files/composed.nix#roster-nixos";
        config.home-manager.users = {
          gen = {
            imports = [
              (resolveInput "features" "nvf" "extraHomeModules" "nvf.homeModules.default")
              featureModules.dev
              featureModules.gaming
              featureModules.ai
              featureModules.claude-code
              featureModules.communications
              featureModules.nvf
              featureModules.openclaw
              featureModules.vpn
            ];

            # The same release as the system. One value, so the two
            # cannot drift apart.
            home.stateVersion = "26.05";
          };
          media = {
            imports = [
              featureModules.vpn
            ];

            # The same release as the system. One value, so the two
            # cannot drift apart.
            home.stateVersion = "26.05";
          };
        };
      }

      # Tier 3: the home-manager settings every account gets.
      ./users

      # Tier 4: one module per account, in name order.
      ./users/gen.nix
      ./users/media.nix
    ];
  };
in {
  compose = hostName:
    modulesByHost.${hostName}
    or (throw "fleet: no host '${hostName}' (known: nixos)");

  # The host set, by NAME. ./flake.nix maps over this to build
  # `nixosConfigurations`, and it uses nothing but the names. A host's
  # data is already resolved into `modulesByHost` above, so a copy here
  # would be a second place that data lives.
  hostSpecs = {
    nixos = {};
  };

  # Plain data for tools outside Nix. ../../../check_graph.py reads this
  # instead of parsing .nix, and ../tasks/check.yml publishes it as the
  # `fleet` fact that the switch, health and install task files use.
  export = {
    # From the roles. `lib.seq` forces each role file's import. Nothing
    # else references it now that a role's data lives in YAML, and a file
    # nothing imports is a file nothing checks.
    kernelByRole = {
      desktop = lib.seq roleOutputs.desktop "zen";
    };

    capabilities = {
      autologin = {
        tier = 1;
        description = "SDDM autologin, but only if this account logged in last";
      };
      gamemode = {
        tier = 1;
        description = "the GameMode daemon, plus group membership for who asked";
      };
      graphics_32bit = {
        tier = 1;
        description = "32-bit graphics drivers, for the 32-bit Steam client and most games";
      };
      linger = {
        tier = 3;
        description = "keep this account's systemd user units running without a login session";
      };
      networkmanager = {
        tier = 1;
        description = "membership of the networkmanager group, for the accounts whose features drive NetworkManager";
      };
      sudo_nopasswd = {
        tier = 1;
        description = "passwordless sudo, for the accounts that requested it";
      };
    };

    # EVERY system's `extraModules`, resolved. That holds whether or not a
    # role lists the system, and whether or not a host uses it. Host
    # `nixos` declares no `disk`, so nothing in its closure forces
    # `systems.disk`'s. Measured: miscopying units.yml's
    # `disko.nixosModules.disko` as `disko.nixosModule.TYPO` left the gate
    # green AND rebuilt the baseline closure hash exactly. The throw would
    # first be heard during `fleet install` of a host with a `disk`, which
    # is the path that wipes the disk. The gate already evaluates this, so
    # forcing it here is free. It is a boolean because a module cannot be
    # serialised: a path and a lambda both land here, and a lambda cannot
    # go through `--json`.
    #
    # `lib.seq (import ./systems/<name>.nix)` forces the system's MODULE
    # FILE for the same reason. This check replaces one that was lost when
    # the unit flakes collapsed. A system used to be a flake input, so Nix
    # read its flake.nix every time it resolved the lock, and a broken unit
    # could not sit in the tree unevaluated. Now a system is a path, and
    # `./systems/disk.nix` is named in NO host's module list, because host
    # `nixos` declares no `disk`. So without this, nothing would evaluate
    # it at all. Forcing the import to WHNF parses the file and proves it
    # is the lambda a module has to be. Like `modulesResolve` it is
    # shallow, and like `features` below it wraps the attrset in `lib.seq`
    # so the EXPORTED SHAPE stays the same.
    #
    # The signal needs `nix eval --json`. A `lib.seq` nested inside an
    # attrset is only visible once something FORCES that attrset, and
    # measured, `nix eval` WITHOUT --json prints a failed attribute as
    # `«error: ...»` and exits 0. Both readers pass --json:
    # ../../../check_graph.py's nix_export() and ../tasks/check.yml. And
    # check_graph.py's check (18) imports every one of these files itself
    # with nix-instantiate, so the gate does not lean on this alone.
    systems = {
      base = lib.seq (import ./systems/base.nix) {
        extraModulesResolve = modulesResolve systemExtraModules.base;
      };
      desktop = lib.seq (import ./systems/desktop.nix) {
        extraModulesResolve = modulesResolve systemExtraModules.desktop;
      };
      disk = lib.seq (import ./systems/disk.nix) {
        extraModulesResolve = modulesResolve systemExtraModules.disk;
      };
      hardware-nixos = lib.seq (import ./systems/hardware-nixos.nix) {
        extraModulesResolve = modulesResolve systemExtraModules.hardware-nixos;
      };
      tweaks = lib.seq (import ./systems/tweaks.nix) {
        extraModulesResolve = modulesResolve systemExtraModules.tweaks;
      };
    };

    # The same forcing as `systems` above, and on purpose NOT a key of its
    # own. The closure forces a feature's `extraHomeModules` only for
    # features an account really turns on, so a feature nobody turns on
    # would resolve nowhere. `lib.seq` leaves the exported shape alone and
    # still covers every feature.
    features = {
      ai = lib.seq (modulesResolve featureExtraHomeModules.ai) {
        units = [];
        requires = [];
      };
      claude-code = lib.seq (modulesResolve featureExtraHomeModules.claude-code) {
        units = [];
        requires = [];
      };
      communications = lib.seq (modulesResolve featureExtraHomeModules.communications) {
        units = [];
        requires = [];
      };
      dev = lib.seq (modulesResolve featureExtraHomeModules.dev) {
        units = ["app-code@*.service"];
        requires = [];
      };
      gaming = lib.seq (modulesResolve featureExtraHomeModules.gaming) {
        units = ["app-Deadlock*"];
        requires = ["graphics_32bit" "gamemode"];
      };
      nvf = lib.seq (modulesResolve featureExtraHomeModules.nvf) {
        units = [];
        requires = [];
      };
      openclaw = lib.seq (modulesResolve featureExtraHomeModules.openclaw) {
        units = ["openclaw.service"];
        requires = ["linger"];
      };
      vpn = lib.seq (modulesResolve featureExtraHomeModules.vpn) {
        units = [];
        requires = ["networkmanager"];
      };
    };

    hosts = {
      nixos = {
        role = "desktop";
        stateVersion = "26.05";
        hasDisk = false;
        diskDevice = null;
        hardwareSource = "hardware";
        accounts = {
          gen = {
            features = ["dev" "gaming" "ai" "claude-code" "communications" "nvf" "openclaw" "vpn"];
            requires = ["sudo_nopasswd" "linger" "autologin"];
          };
          media = {
            features = ["vpn"];
            requires = [];
          };
        };
      };
    };
  };
}
