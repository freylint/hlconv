# Tier 0. Host `nixos`'s filesystems, microcode and kernel modules. No two
# machines share these, so ../../../../inventory/host_vars/nixos.yml names this
# system itself, while the role names the rest.
#
# Wired in by NAME, not by import. `systems: hardware-nixos:` in
# ../../meta/units.yml is this unit's hand-written data.
# ../../../../compile_manifest.py works that into the generated composer
# ../composed.nix, and the composer imports this file by path. For why a system
# is a plain module and not a flake, see ../flake.nix, on its `inputs` block.
# The contract is the closed schemas in ../../../../compile_manifest.py.
#
# Tier 0, and one machine only. This used to be ../system/hardware.nix, which
# read as if it were shared and is not. The filesystem UUIDs, the AMD microcode
# and the kvm-amd module all belong to one machine. It now sits next to that
# machine's host spec, so host #2 gets its own.
#
# nixpkgs.hostPlatform says which machine this is, so the composer writes it
# from `system` in the host's own hand-written data, through ../composed.nix.
{
  config,
  lib,
  modulesPath,
  ...
}: {
  imports = [(modulesPath + "/installer/scan/not-detected.nix")];

  boot.initrd.availableKernelModules = ["xhci_pci_prom21" "ahci" "nvme" "xhci_pci" "usbhid" "usb_storage" "sd_mod"];
  boot.kernelModules = ["kvm-amd"];

  # Named by LABEL, not by UUID, and that is a deliberate trade.
  #
  # A filesystem UUID identifies one filesystem on one machine, so writing it
  # here puts a fingerprint of this box in a public git repo. A label does the
  # same job for mounting and says nothing about which machine it is: every
  # host built from this fleet can call its root `root`.
  #
  # The cost is uniqueness. A UUID is unique by construction; a label is unique
  # only by convention. If a second disk shows up carrying the same label, the
  # match is ambiguous and the wrong one can win. Measured on this host while
  # an Arch installer was attached: its partitions are `COS_202608` and
  # `ARCHISO_EFI`, so nothing collides today. Both links resolve to the
  # intended partitions, `by-label/root` to nvme0n1p2 and
  # `by-partlabel/EFI` to nvme0n1p1.
  #
  # The failure is also the mild one. Getting this wrong fails to boot; it does
  # not destroy anything. That is why ../systems/disk.nix still asserts on
  # `/dev/disk/by-id/` instead: partitioning is the one place in this fleet
  # where naming the wrong device wipes data, so it keeps the identifier that
  # cannot be ambiguous.
  fileSystems."/" = {
    device = "/dev/disk/by-label/root";
    fsType = "ext4";
  };

  # by-PARTlabel, not by-label, because this ESP has no filesystem label at
  # all. `lsblk -no LABEL /dev/nvme0n1p1` prints nothing, while its GPT
  # partition name is `EFI`. Relabelling the ESP to match the root filesystem's
  # spelling would mean touching a mounted boot partition for tidiness, which
  # is not a trade worth making.
  fileSystems."/boot" = {
    device = "/dev/disk/by-partlabel/EFI";
    fsType = "vfat";
    options = ["fmask=0077" "dmask=0077"];
  };

  # Written out instead of left to the default. This host has no swap device at
  # all, which is the premise the zram config in ./base.nix rests on.
  swapDevices = [];

  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
