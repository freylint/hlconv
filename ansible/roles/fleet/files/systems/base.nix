# The base system config, for every host in the fleet.
#
# This is tier 1, and the tier hierarchy bounds it. Capability-owned settings,
# like 32-bit graphics, passwordless sudo and autologin, are not written here.
# The capability bus writes them. They are written in ../../meta/capabilities.yml
# and expanded into ../composed.nix. Values from lower tiers arrive through
# ../fleet-options.nix.
#
# Nothing checks "bounded" any more. It is a habit now. The tier guard that
# turned a definition in the wrong file into a build failure needed Nix's own
# way of tracing a definition to a file, and it did not survive the composer
# moving into Ansible.
#
# This file is wired in by NAME, not by import. `systems: base:` in
# ../../meta/units.yml is this unit's hand-written data.
# ../../../../compile_manifest.py works that into the generated composer
# ../composed.nix, and the composer imports this file by path. For why a system
# is a plain module and not a flake, see ../flake.nix, on its `inputs` block.
# The contract is the closed schemas in ../../../../compile_manifest.py.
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
  # (`fleet.kernel`), and the composer in ../composed.nix writes it per host.

  # Memory: compressed swap in RAM, with a disk tier behind it.
  #
  # This host started with no swap at all. So the kernel had nowhere to put a
  # cold anonymous page, and the only way out of a sudden demand for memory was
  # the OOM killer. Measured with the desktop apps from the feature flakes in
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
    enable = config.fleet.zram;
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
  #
  # A swapfile is that next step. It does NOT move cold pages off zram. The
  # priorities below make the kernel fill zram first and spill here only when
  # zram is full, and nothing moves pages back down afterwards. The win is that
  # the spill exists at all, so a demand for memory past the zram ceiling now
  # waits on an NVMe write instead of killing a process. Whatever lands here is
  # the coldest thing around, because everything warm is already in zram.
  #
  # Really moving cold pages would be zram writeback, and that needs a BLOCK
  # DEVICE of its own, a partition and not a file. This host has one disk, with
  # the root filesystem on it. A flake cannot reach that without
  # repartitioning, so we do not try here.
  #
  # This uses the same flag as zram rather than one of its own. In practice
  # `fleet.zram` marks a host where RAM is the thing running out, which is
  # exactly the host that wants an overflow tier. A builder with 128 GB wants
  # neither.
  swapDevices = lib.mkIf config.fleet.zram [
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
  services.journald.extraConfig = "RuntimeMaxUse=64M";

  # Networking. A hostname says which machine this is, so it comes from the
  # host's own spec, through ../fleet-options.nix. This file is evaluated for
  # every host, and only one of them is "nixos".
  networking.hostName = config.fleet.hostName;
  networking.networkmanager.enable = true;

  # Locale and time. The zone is fleet policy (`fleet_policy.timeZone` in
  # ../../../../inventory/group_vars/all.yml), and a host cannot override it. A
  # fleet usually shares one zone, and no host used the override. The locale
  # settings below are fleet-wide too.
  time.timeZone = config.fleet.timeZone;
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

  # niri, SDDM and autologin live in ./desktop.nix. The `desktop` role names
  # that file for hosts with a screen: see `roles: desktop: systems:` in
  # ../../meta/units.yml.

  # 32-bit graphics and GameMode come from the `graphics_32bit` and `gamemode`
  # capabilities. Those are written in ../../meta/capabilities.yml, asked for by
  # `features: gaming:` in ../../meta/units.yml, and granted by the bus. They
  # are on for hosts with the feature and absent on hosts without it, with no
  # edit here either way. The `gamemode` capability also puts the accounts that
  # asked into the `gamemode` group. How hard GameMode tunes is ./tweaks.nix's
  # job (see programs.gamemode.settings there).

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

    # Memory. Measured at about 3.0 GiB across 14 processes, which makes it
    # the biggest single user on this host.
    #
    # Checked against the defaults this Firefox really ships (160.0.1).
    # Fission is on, which is what the "Isolated Web Content" processes are,
    # so the cap that applies is processCount.webIsolated, default 4. Plain
    # dom.ipc.processCount, default 8, controls the non-Fission path and is not
    # what is taking the memory. browser.tabs.unloadOnLowMemory does not exist
    # in 160 any more.
    preferences = {
      # Cut the isolated content processes in half. There is a real cost:
      # sites share processes, so one heavy tab can stall its neighbours, and
      # the isolation gets coarser. Put it back to 4 if browsing feels
      # worse.
      "dom.ipc.processCount.webIsolated" = 2;

      # The back/forward cache. The default of -1 means "scale with total
      # RAM", which on 16 GiB keeps several full page snapshots per tab. A 2
      # keeps one-step Back instant and lets the rest reload.
      "browser.sessionhistory.max_total_viewers" = 2;
    };

    # The module locks preferences by default, which would stop you changing
    # the ones above from about:config. These are starting points, not
    # policy.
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
  # Chrome memory. Measured at about 1.5 GiB across 15 processes. Chrome is a
  # per-user package (see ../features/ai/home.nix), but it takes its settings
  # from a machine-wide enterprise policy, which has to be written here.
  #
  # Memory Saver throws away background tabs. A discarded tab stays on the tab
  # strip and reloads when you click it. MemorySaverModeSavings does nothing
  # unless Memory Saver is on, which is why both keys are here. Level 2 is the
  # most aggressive. Checked that this build reads /etc/opt/chrome/policies:
  # that path is compiled into the binary, and it is not the /etc/chromium
  # one.
  environment.etc."opt/chrome/policies/managed/memory-saver.json".text = builtins.toJSON {
    HighEfficiencyModeEnabled = true;
    MemorySaverModeSavings = 2;
  };

  # Chrome extensions, the match for policies.ExtensionSettings above. Same
  # mechanism, same goal, different browser. Chrome has nothing like Firefox's
  # install_url. Here the key IS the Chrome Web Store ID, checked against the
  # store listing for Bitwarden Password Manager, and update_url is the store's
  # own update service, which any mode that installs rather than just allows
  # has to have.
  #
  # "normal_installed" matches the Firefox entries: installed with no prompt
  # for every account on first launch, and still switchable off from
  # chrome://extensions. "force_installed" would work too, but it cannot be
  # turned off, and ExtensionInstallForcelist is the same trap under an older
  # name.
  #
  # This is a separate file from memory-saver.json because Chrome merges every
  # JSON in this directory. One file per topic, so a broken policy takes out
  # one of them instead of both.
  environment.etc."opt/chrome/policies/managed/extensions.json".text = builtins.toJSON {
    ExtensionSettings = {
      # Bitwarden
      "nngceckbapebfimnlniiiahkandclblb" = {
        installation_mode = "normal_installed";
        update_url = "https://clients2.google.com/service/update2/crx";
      };
    };
  };

  # allowUnfree, plus openclaw's insecure-package allowance. Both are written
  # exactly once, in ../nixpkgs-config.nix, which ../flake.nix also reads for
  # its own `pkgs`. This module is HANDED the value as the `nixpkgsConfig`
  # argument, set by the composer in ../composed.nix, instead of importing it.
  # Why it is set up that way, and why the insecure version string is pinned,
  # are both explained in ../nixpkgs-config.nix.
  nixpkgs.config = nixpkgsConfig;

  # Put ~/.local/bin on PATH, for every account on every host. That is the
  # directory `pip --user`, `cargo install`, `npm -g` with a user prefix, and a
  # hand-dropped script all write to, and nothing on a NixOS box puts it on
  # PATH by default.
  #
  # This uses the NixOS option instead of a line of shell, and it expands to
  # exactly one line: `export PATH="$HOME/.local/bin:$PATH"`, added to
  # /etc/profile after the generated /etc/set-environment that builds the rest
  # of PATH. It is per user by its own nature, because $HOME belongs to the
  # shell that reads it and is not a path fixed at build time. So one line
  # covers every account, root included, and an account with no such directory
  # is unaffected.
  #
  # This is deliberately NOT home-manager's `home.sessionPath` in
  # ../users/default.nix. That is the obvious place to reach for and it does
  # nothing here. It feeds hm-session-vars.sh, and nothing on this host sources
  # that file. Checked, not assumed: in a login shell,
  # __HM_SESS_VARS_SOURCED is unset and QT_QPA_PLATFORMTHEME is unset, and no
  # file under /etc mentions it. The variables from that module reach the
  # session a different way, through
  # ~/.config/environment.d/10-home-manager.conf, which home-manager builds
  # from `systemd.user.sessionVariables` and not from sessionPath. So the
  # home-manager route would have looked right in the diff and left PATH
  # exactly as it was.
  environment.localBinInPath = true;

  # Available to every account and to root, because rebuilds and the flake
  # itself live in a git repo.
  environment.systemPackages = with pkgs; [
    git
  ];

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
  system.stateVersion = config.fleet.stateVersion;
}
