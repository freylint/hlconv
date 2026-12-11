# A reserved system name. The composer attaches it only to a host with a
# `disk` spec, and no role lists it.
#
# It is wired in by name, not by import. `systems: disk:` in
# ../../meta/units.yml is this unit's hand-written data.
# ../../../../compile_manifest.py works that into the generated composer
# ../composed.nix, and the composer imports this file by path. For why a system
# is a plain module and not a flake, see ../flake.nix, on its `inputs` block.
#
# This system uses an input it does not own. Partitioning needs disko's NixOS
# module imported next to the layout that uses it, and this file does not reach
# into `inputs` to say so. `extraModules` is written in ../../meta/units.yml
# under `systems: disk:` as a dotted attribute path, and the generated composer
# (../composed.nix) resolves it against the root flake's inputs. The reason for
# the field itself sits on the entry in the YAML.
#
# Keeping `extraModules` apart from the module is a choice, not a rule.
# ../flake.nix passes `inputs` to every module through `specialArgs`, so this
# file could import disko's module itself. Writing the reference in the YAML
# instead puts every unit's outside dependency in one place the compiler reads,
# and it lets you read this file without knowing what the root flake pins.
#
# What follows is partitioning for a first install, written down, from a host's
# `disk` spec.
#
# There is one shape here on purpose: GPT, an ESP, optional swap, and an ext4
# root filling the rest. A fleet that needs three layouts can grow this into a
# choice. A fleet that needs one should not pay for three.
#
# Only a host with a `disk` spec gets this module. So a machine that is already
# installed, like `nixos`, never evaluates disko, and a rebuild cannot
# repartition it.
{
  lib,
  disk,
  ...
}: {
  assertions = [
    {
      assertion = lib.hasPrefix "/dev/disk/by-id/" disk.device;
      message =
        "fleet: disk.device is '${disk.device}', which is not a /dev/disk/by-id path."
        + " Kernel names like /dev/nvme0n1 can reorder between boots, and this is"
        + " the one option in the fleet where naming the wrong device destroys data.";
    }
  ];

  disko.devices.disk.main = {
    inherit (disk) device;
    type = "disk";
    content = {
      type = "gpt";
      partitions =
        {
          ESP = {
            # systemd-boot keeps each generation's kernel and initrd in the
            # ESP, so this size decides how many generations fit in /boot. 1G
            # is generous on purpose, for that reason.
            size = "1G";
            type = "EF00";
            content = {
              format = "vfat";
              mountpoint = "/boot";
              # Same goal as the installed host's /boot options in
              # ./hardware-nixos.nix. On vfat, `umask=0077` would mean the same
              # thing, but this spelling is the one proven on real hardware.
              mountOptions = ["fmask=0077" "dmask=0077"];
              type = "filesystem";
            };
          };
        }
        // lib.optionalAttrs (disk.swap or null != null) {
          swap = {
            size = disk.swap;
            content = {
              type = "swap";
              discardPolicy = "once";
            };
          };
        }
        // {
          root = {
            size = "100%";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };
        };
    };
  };
}
