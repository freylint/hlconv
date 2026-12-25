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
  # No boot.kernelPackages here. The kernel line belongs to the host's role
  # (`fleet.kernel`), and .the composer writes it per host.

  # Memory: compressed swap in RAM, with a disk tier behind it.
  #
  # This host started with no swap at all. So the kernel had nowhere to put a
  # cold anonymous page, and the only way out of a sudden demand for memory was
  # the OOM killer. Measured with the desktop apps from the features in
  # ../features/ running: Committed_AS was about 35 GiB against a 7.6 GiB
  # CommitLimit.
  #
  # zram is a block device that lives in RAM and compresses what it holds, so a
  # page swapped there usually takes a third to a half of its space. That is
  # headroom bought with CPU instead of disk. It does not make the apps use
  # less memory. It raises the ceiling before memory pressure turns into a
  # killed process.
  zramSwap = {
    # Per host. A builder with real swap and 128 GB of RAM does not want
    # this.
    # mkDefault so a machine with real swap and plenty of RAM can turn it
    # off without fighting this module.
    enable = lib.mkDefault true;
    # Both of these are the nixpkgs defaults. They are written out so an
    # upstream change shows up in a diff here instead of quietly changing how
    # this host behaves.
    algorithm = "zstd";
    # This is a ceiling on the device, not a reservation. zram holds RAM only
    # for pages that really got swapped into it.
    memoryPercent = 50;
    # Written out because the swapfile below has to sort under it, and an
    # order written in only one of the two places is a trap.
    priority = 5;
  };

  # The tier under zram, for when zram is not enough.
  #
  # zram on its own has a ceiling that is easy to miss. Its compressed data
  # lives in RAM, so a full device is RAM the apps cannot have. Measured during
  # a game, this host hit memory.swap.peak 6.71 GiB against a 7.6 GiB device,
  # 88% full, and twice went past it into OOM kills: Discord first, then
  # steamwebhelper. Past that point there is nowhere else to go, because zram
  # is the only place a page can land.
  swapDevices = lib.mkIf config.zramSwap.enable [
    {
      # /var, not /. It is on the same filesystem either way here, but it
      # stays out of the root directory listing. NixOS creates it and runs
      # mkswap on it at the first activation.
      device = "/var/lib/swapfile";
      # 16 GiB, which is one full RAM's worth, so a whole stuck working set
      # can land here. That is 0.1% of the 543 GiB free on this disk. The size
      # is in MiB.
      size = 16384;
      # Below zram's 5. The kernel uses the higher priority first, so this is
      # reached only when zram is full, which is the whole point of this tier.
      # With no number, a swapfile defaults to -2 and would still sort last.
      # But the order is the thing this block turns on, so it is written
      # down.
      priority = 1;
    }
  ];

  # Reaching zram costs a memory copy and some CPU, where a disk costs
  # milliseconds. So we would rather swap cold anonymous pages than drop page
  # cache. The default of 60 is tuned for a spinning disk. Values above 100
  # have been allowed since Linux 5.8, and they are the usual setting where
  # zram is the first swap. The swapfile above does not change this.
  # Swappiness decides whether to swap at all, not which device gets the page,
  # and the device the kernel reaches for first is still zram.
  boot.kernel.sysctl."vm.swappiness" = 180;

  # The runtime journal lives on /run, which is RAM. The default cap is 10% of
  # /run, about 390 MiB here. 64 MiB is plenty for one boot's worth of logs,
  # and it limits what a burst of logging can take. Journals kept under /var
  # are not affected.
  # `settings.Journal`, not the `extraConfig` string this used to be. nixpkgs
  # removed extraConfig, and removed it LOUDLY: the build fails with "no longer
  # has any effect" rather than carrying on with the option ignored. That is the
  # good kind of removal.
  services.journald.settings.Journal.RuntimeMaxUse = "64M";

  # A ceiling on core dumps kept under /var/lib/systemd/coredump.

  systemd.coredump.settings.Coredump = {
    MaxUse = "1G";
  };

  # Networking. A hostname says which machine this is, so it comes from the
  # host's own spec, through the fleet options module. This file is evaluated for
  # every host, and only one of them is "nixos".
  networking.networkmanager.enable = true;

  # Locale and time. The zone is fleet policy (`fleet_policy.timeZone` in
  # ../../../../inventory/group_vars/all.yml), and a host cannot override it. A
  # fleet usually shares one zone, and no host used the override. The locale
  # settings below are fleet-wide too.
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

    # Extensions for every user, set by enterprise policy and pulled from
    # addons.mozilla.org on first launch. "normal_installed" turns them on with
    # no prompt and still lets someone remove them by hand.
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
  # allowUnfree, plus openclaw's insecure-package allowance.
  #
  # Both are written exactly once, as the `nixpkgsConfig` binding in
  # ../flake.nix. Two things read it: the flake's own `pkgs`, and this module.
  # This one is HANDED the value as the `nixpkgsConfig` argument, through
  # `specialArgs` on the nixosSystem call, instead of importing it.
  #
  # The point of the single binding is that the two readers cannot disagree. A
  # package allowed for the host but refused by `nix build` from the command
  # line, or the other way round, fails with nothing saying why.
  #
  # It used to be its own file beside the flake, imported by .the composer and
  # handed over the same way. That file is gone and the value moved up into
  # the flake; nothing else about the arrangement changed. Why the insecure
  # version string is pinned to an exact version is explained in ../flake.nix.
  nixpkgs.config = nixpkgsConfig;

  environment = {
    localBinInPath = true;
    systemPackages = with pkgs; [
      git
    ];
    etc = {
      # Chrome extensions, the match for programs.firefox's
      # policies.ExtensionSettings above. Same mechanism, same goal, different
      # browser. Chrome has nothing like Firefox's install_url. Here the key IS
      # the Chrome Web Store ID, checked against the store listing for
      # Bitwarden Password Manager, and update_url is the store's own update
      # service, which any mode that installs rather than just allows has to
      # have.
      "opt/chrome/policies/managed/extensions.json".text = builtins.toJSON {
        ExtensionSettings = {
          # Bitwarden
          "nngceckbapebfimnlniiiahkandclblb" = {
            installation_mode = "normal_installed";
            update_url = "https://clients2.google.com/service/update2/crx";
          };
        };
      };
      # Chrome memory. Measured at about 1.5 GiB across 15 processes. Chrome is a
      # per-user package (see ../features/ai/home.nix), but it takes its settings
      # from a machine-wide enterprise policy, which has to be written here.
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

  # The first NixOS release installed on this machine. It is per host, declared
  # in that host's own spec. A machine installed next year starts at next
  # year's release and must not pick up this one. The composer feeds the same
  # value to home-manager (see ../users/default.nix).
}
