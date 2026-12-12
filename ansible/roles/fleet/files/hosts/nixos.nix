# GENERATED FILE: do not edit.
#
# Host 'nixos', as ../../tasks/compose/ worked it out. One target per
# host, so `git diff` on this file shows what changed about THIS machine and
# nothing else.
#
# It is written from the fleet's hand-written data: ../../meta/units.yml,
# ../../meta/capabilities.yml, ../../../../inventory/group_vars/all.yml and
# ../../../../inventory/host_vars/nixos.yml. The fleet role's `check`
# operation renders it before anything evaluates, so what gets deployed is
# always what was just compiled. Edit those files. An edit here is wiped on the
# next `fleet check`.
#
# The ORDER of the lists below is load-bearing. List-valued NixOS options merge
# in module order, so `systems`, each account's `homeImports` and the grants
# are in the order the data asked for, not sorted.
#
# ../fleet.nix is where these become a module list, and why they are in that
# order.
{
  fleet,
  inputs,
  lib,
}:
fleet.host {
  name = "nixos";
  role = "desktop";
  hardwareSource = "hardware";
  system = "x86_64-linux";
  stateVersion = "26.05";
  kernel = "zen";
  zram = true;

  # Fleet-wide. A host cannot override it.
  timeZone = "America/New_York";

  # The role's tier-1 units plus the units of every feature that is on,
  # sorted. Derived, so deleting a feature takes its units with it.
  backgroundUnits = ["app-Deadlock*" "app-code@*.service" "app-firefox@*.service" "dbus-*-org.freedesktop.Notifications@0.service" "openclaw.service" "waybar.service"];

  # Tier 1 from the role, then this host's own tier-0 hardware, then
  # partitioning if it declares a disk. Each `extraModules` is imported before
  # the module that uses it.
  systems = [
    {
      module = ../systems/base.nix;
      extraModules = [];
    }
    {
      module = ../systems/desktop.nix;
      extraModules = [];
    }
    {
      module = ../systems/tweaks.nix;
      extraModules = [];
    }
    {
      module = ../systems/hardware-nixos.nix;
      extraModules = [];
    }
  ];

  # Every capability something on this host asked for, in the order it was
  # first asked for, with the body pasted word for word from
  # ../../meta/capabilities.yml. Nothing parses it on the way through: Nix is
  # still the only thing that reads it as Nix.
  grants = [
    {
      capability = "sudo_nopasswd";
      requesters = ["gen"];
      accounts = ["gen"];
      body = {requesters, ...}: {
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
    }
    {
      capability = "linger";
      requesters = ["gen" "openclaw"];
      accounts = ["gen"];
      body = {accounts, ...}:
        lib.mkMerge (map (u: {users.users.${u}.linger = true;}) accounts);
    }
    {
      capability = "autologin";
      requesters = ["gen"];
      accounts = ["gen"];
      body = {requesters, ...}: {
        services.fleet.autologinUser = lib.head (lib.sort (a: b: a < b) requesters);
      };
    }
    {
      capability = "graphics_32bit";
      requesters = ["gaming"];
      accounts = ["gen"];
      body = _: {hardware.graphics.enable32Bit = true;};
    }
    {
      capability = "gamemode";
      requesters = ["gaming"];
      accounts = ["gen"];
      body = {accounts, ...}:
        lib.mkMerge (
          [{programs.gamemode.enable = true;}]
          ++ map (u: {users.users.${u}.extraGroups = ["gamemode"];}) accounts
        );
    }
    {
      capability = "networkmanager";
      requesters = ["vpn"];
      accounts = ["gen" "media"];
      body = {accounts, ...}:
        lib.mkMerge (
          map (u: {users.users.${u}.extraGroups = ["networkmanager"];}) accounts
        );
    }
    {
      capability = "sunshine_host";
      requesters = ["sunshine"];
      accounts = ["gen"];
      body = _: {
        services.sunshine = {
          enable = true;
          capSysAdmin = true;
          openFirewall = true;
        };
      };
    }
  ];

  # One entry per account, in name order, which is the order Nix walks an
  # attribute set in. `homeImports` keeps the authored feature order, because
  # that order reaches the roster's module imports.
  accounts = {
    gen = {
      module = ../users/gen.nix;
      features = ["dev" "gaming" "ai" "claude-code" "communications" "nvf" "openclaw" "vpn" "sunshine" "quarto"];
      requires = ["sudo_nopasswd" "linger" "autologin"];
      homeImports = [
        (fleet.resolveInput "features" "nvf" "extraHomeModules" "nvf.homeModules.default")
        ../features/dev/home.nix
        ../features/gaming/home.nix
        ../features/ai/home.nix
        ../features/claude-code/home.nix
        ../features/communications/home.nix
        ../features/nvf/home.nix
        ../features/openclaw/home.nix
        ../features/vpn/home.nix
        ../features/sunshine/home.nix
        ../features/quarto/home.nix
      ];
    };
    media = {
      module = ../users/media.nix;
      features = ["vpn"];
      requires = [];
      homeImports = [
        ../features/vpn/home.nix
      ];
    };
  };
}
