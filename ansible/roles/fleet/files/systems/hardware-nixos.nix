# Hardware-specific filesystems, microcode, and kernel modules for host `nixos`.
{
  config,
  lib,
  modulesPath,
  ...
}: {
  imports = [(modulesPath + "/installer/scan/not-detected.nix")];

  boot.initrd.availableKernelModules = ["xhci_pci_prom21" "ahci" "nvme" "xhci_pci" "usbhid" "usb_storage" "sd_mod"];
  boot.kernelModules = ["kvm-amd"];

  # Mount by label so no machine-specific UUID sits in git.
  fileSystems."/" = {
    device = "/dev/disk/by-label/root";
    fsType = "ext4";
  };

  # Use GPT partition label since this ESP has no filesystem label.
  fileSystems."/boot" = {
    device = "/dev/disk/by-partlabel/EFI";
    fsType = "vfat";
    options = ["fmask=0077" "dmask=0077"];
  };

  # Swap is handled by zram and /var/lib/swapfile in ./base.nix.
  swapDevices = [];

  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
