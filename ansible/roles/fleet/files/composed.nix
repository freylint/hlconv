# GENERATED FILE -- do not edit, and do not commit.
#
# ../templates/composed.nix.j2 writes this out of the fleet's hand-written
# data: ../meta/units.yml, ../meta/capabilities.yml,
# ../../../inventory/group_vars/all.yml, and one
# ../../../inventory/host_vars/<name>.yml per host. Edit those. An edit here is
# wiped on the next `fleet check`, and a commit of it fails the gate.
#
# Why it is generated, what that bought and what it cost: ../meta/nix.yml.
{
  lib,
  inputs,
}: let
  # The helpers that have to stay in Nix, hand-written in ./fleet-lib.nix.
  #
  # They used to sit here, as 111 lines of this template with no Jinja in
  # them, which meant a third of the generated file below could never change.
  # That file exists so `git diff` shows what a change to the fleet's data did,
  # and a third of it was answering "nothing, as always". Their reasoning moved
  # with them; ./fleet-lib.nix says why each one cannot be generated.
  inherit
    (import ./fleet-lib.nix {inherit lib inputs;})
    kernelPackagesFor
    modulesResolve
    resolveInput
    unitOutput
    ;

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
    sunshine =
      (unitOutput "features" "sunshine" ["module"]
        (inputs.feature-sunshine.fleetFeature {inherit inputs;}))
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
    sunshine = [];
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

    sunshine_host = _: {
      services.sunshine = {
        enable = true;
        capSysAdmin = true;
        openFirewall = true;
      };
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
          {
            _file = "ansible/roles/fleet/meta/capabilities.yml#sunshine_host";
            config = capApply.sunshine_host {
              requesters = ["sunshine"];
              accounts = ["gen"];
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
              featureModules.sunshine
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
  # One attribute per host, the finished module list. ./flake.nix names each
  # one as its own `nixosConfigurations` target.
  inherit modulesByHost;

  # Plain data for tools outside Nix. ../tasks/graph/ reads this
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
      sunshine_host = {
        tier = 1;
        description = "the Sunshine game-stream daemon, plus the system access it needs to capture a screen";
      };
    };

    # Every system's `extraModules` and module file, forced. A unit no host
    # uses would otherwise never be evaluated at all.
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
      sunshine = lib.seq (modulesResolve featureExtraHomeModules.sunshine) {
        units = [];
        requires = ["sunshine_host"];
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
            features = ["dev" "gaming" "ai" "claude-code" "communications" "nvf" "openclaw" "vpn" "sunshine"];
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
