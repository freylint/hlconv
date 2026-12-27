# Disko partition layout for fresh installs (GPT, ESP, optional swap, ext4 root).
# Not imported by already-installed hosts so rebuilds cannot repartition them.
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
            # 1 GiB gives systemd-boot room for multiple generations.
            size = "1G";
            type = "EF00";
            content = {
              format = "vfat";
              mountpoint = "/boot";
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
