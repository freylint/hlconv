# The base system config, for every host in the fleet.
{
  config,
  lib,
  nixpkgsConfig,
  pkgs,
  ...
}: {
  # Needed so later rebuilds can evaluate the fleet's root flake.
  nix.settings.experimental-features = ["nix-command" "flakes"];

  # Boot
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Compressed swap in RAM so memory spikes hit zram before OOM.
  zramSwap = {
    # mkDefault so hosts with plenty of RAM and disk swap can disable zram.
    enable = lib.mkDefault true;
    algorithm = "zstd";
    memoryPercent = 50;
    # Higher priority than the disk swapfile below so zram fills first.
    priority = 5;
  };

  # Disk swap tier for overflow when zram is full.
  swapDevices = lib.mkIf config.zramSwap.enable [
    {
      device = "/var/lib/swapfile";
      # 16 GiB (in MiB) so an idle working set can spill out of RAM.
      size = 16384;
      # Below zram priority (5) so disk swap is used last.
      priority = 1;
    }
  ];

  # Prefer compressing anonymous pages into zram over dropping page cache.
  boot.kernel.sysctl."vm.swappiness" = 180;

  # Cap runtime journal in /run (RAM) so log bursts cannot starve memory.
  services.journald.settings.Journal.RuntimeMaxUse = "64M";

  # A ceiling on core dumps kept under /var/lib/systemd/coredump.

  systemd.coredump.settings.Coredump = {
    MaxUse = "1G";
  };

  # Hostname is set per host under ../hosts/.
  networking.networkmanager.enable = true;

  # Locale and timezone.
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Printing
  services.printing.enable = true;

  # Audio: PipeWire
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # jack.enable = true;
  };

  # Users are defined in ../users/

  # Programs / packages
  programs.firefox = {
    enable = true;
    preferencesStatus = "default";

    # Install extensions via policy so users can still toggle or remove them.
    policies.ExtensionSettings = {
      # uBlock Origin
      "uBlock0@raymondhill.net" = {
        install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
        installation_mode = "normal_installed";
      };
      # Bitwarden
      "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
        install_url = "https://addons.mozilla.org/firefox/downloads/latest/bitwarden-password-manager/latest.xpi";
        installation_mode = "normal_installed";
      };
    };
  };
  # Shared nixpkgsConfig from ../flake.nix (keeps CLI and host builds aligned).
  nixpkgs.config = nixpkgsConfig;

  environment = {
    localBinInPath = true;
    systemPackages = with pkgs; [
      git
    ];
    etc = {
      # Chrome extensions via enterprise policy (keys are Chrome Web Store IDs).
      "opt/chrome/policies/managed/extensions.json".text = builtins.toJSON {
        ExtensionSettings = {
          # Bitwarden
          "nngceckbapebfimnlniiiahkandclblb" = {
            installation_mode = "normal_installed";
            update_url = "https://clients2.google.com/service/update2/crx";
          };
        };
      };
      # Enable Chrome Memory Saver via system policy.
      "opt/chrome/policies/managed/memory-saver.json".text = builtins.toJSON {
        HighEfficiencyModeEnabled = true;
        MemorySaverModeSavings = 2;
      };
    };
  };

  # Fonts
  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
  ];
  # services.openssh.enable = true;
  # networking.firewall.allowedTCPPorts = [ ];
}
