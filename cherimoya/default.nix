{ config, pkgs, lib, ... }:

let
  reservedHugePages = 250; # 500 MiB at 2 MiB per page
in
{
  imports =
    [
      ./hardware-configuration.nix
      ./desktop.nix
      ./monitor-power.nix
    ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # Graphical boot process.
  boot.plymouth.enable = true;
  
  boot.kernelParams = [
    "hugepages=${toString reservedHugePages}"
    # Force full DP link training to fix USB-C monitor training at HBR2
    # Without this, link training falls back to HBR (2.7 Gbps) instead of
    # HBR2 (5.4 Gbps), causing 4K@60 to degrade to YUV422 6-bpc (green screen)
    "amdgpu.forcelongtraining=1"
    # Keep the NVMe out of its deepest autonomous power state (APST). With the
    # kernel default (100000 us) the drive sleeps after ~100 ms idle and the
    # next IO pays 5-65 ms of wake latency, so every interactive disk access
    # on a mostly idle system starts cold. 5500 us allows PS0-PS3 only.
    "nvme_core.default_ps_max_latency_us=5500"
  ];
  boot.kernel.sysctl = {
    "vm.nr_hugepages" = reservedHugePages;
    # Allow devenv runner VMs (8 GB hugepage-backed) to allocate surplus
    # hugepages on demand instead of permanently reserving them
    "vm.nr_overcommit_hugepages" = 4096;
  };

  # Compress idle pages during parallel builds. LZ4 keeps the CPU cost low.
  zramSwap = {
    enable = true;
    algorithm = "lz4";
  };

  # USB-C monitor link training fixes:
  # 1. Retry at same link rate before falling back (avoids unnecessary HBR3→HBR2 drop)
  # 2. Retry on post-training link loss and fall back to non-LTTPR on repeater failure
  boot.kernelPatches = [
    {
      name = "amdgpu-dpia-same-rate-retry";
      patch = ./amdgpu-dpia-same-rate-retry.patch;
    }
    {
      name = "amdgpu-dpia-link-training-retry";
      patch = ./amdgpu-dpia-link-training-retry.patch;
    }
    {
      # Experimental UCSI 1.2 fallback for the Yoga Slim 7 14APU8's zero version.
      name = "ucsi-lenovo-yoga-slim-7-version";
      patch = ./ucsi-lenovo-yoga-slim-7-version.patch;
    }
  ];

  # Realtek RTL8852CE (rtw89_8852ce) stability workaround. The in-tree driver
  # drops EAPOL frames during roams while in power-save, producing
  # Reason 15 = 4WAY_HANDSHAKE_TIMEOUT, and ASPM L1/L1SS transitions trip
  # firmware errors on Lenovo BIOSes.
  boot.extraModprobeConfig = ''
    options rtw89_core disable_ps_mode=y
    options rtw89_pci  disable_aspm_l1=y disable_aspm_l1ss=y
  '';

  networking.hostName = "cherimoya";
  networking.networkmanager.enable = true;
  networking.networkmanager.wifi.powersave = false;
  networking.nameservers = ["1.1.1.1"];
  networking.extraHosts = ''
   127.0.0.1 cachix app.cachix test.cachix
  '';

  systemd.coredump.settings.Coredump = {
    ExternalSizeMax = "8G";
    ProcessSizeMax = "8G";
    JournalSizeMax = "8G";
  };

  # Enable sound.
  hardware.bluetooth = {
    enable = true;
    settings.General = {
      # required for LE Audio (BAP/ISO) and LC3 codec support
      Experimental = true;
      # enables ISO socket for LE Audio transport
      KernelExperimental = "6fbaf188-05e0-496a-9885-d6ddfdb4e03e";
    };
  };
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };
    pulse.enable = true;
  };

  # https://gitlab.freedesktop.org/pipewire/pipewire/-/issues/4875
  systemd.user.services.pipewire.environment.PULSE_LATENCY_MSEC = "60";
  systemd.user.services.pipewire-pulse.environment.PULSE_LATENCY_MSEC = "60";

  # UPower requests suspend once when the battery reaches 5%. If a wakeup
  # interrupts that sleep, retry while the battery remains critically low.
  systemd.services.low-battery-suspend = {
    description = "Retry suspend while the battery is at or below 5%";
    path = [ pkgs.systemd ];
    serviceConfig.Type = "oneshot";
    script = ''
      # Never suspend on external power, including while charging is paused.
      for supply in /sys/class/power_supply/*; do
        if [ -r "$supply/online" ] && [ "$(cat "$supply/online")" = 1 ]; then
          exit 0
        fi
      done

      for battery in /sys/class/power_supply/*; do
        [ -r "$battery/type" ] || continue
        [ "$(cat "$battery/type")" = Battery ] || continue
        [ "$(cat "$battery/status")" = Discharging ] || continue
        capacity=$(cat "$battery/capacity")
        case "$capacity" in
          ""|*[!0-9]*) continue ;;
        esac
        if [ "$capacity" -le 5 ]; then
          echo "Battery at $capacity% without external power; requesting suspend"
          systemctl suspend --no-block
          exit 0
        fi
      done
    '';
  };
  systemd.timers.low-battery-suspend = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitInactiveSec = "30s";
      AccuracySec = "5s";
      # This timer must not wake the laptop to check its battery.
      WakeSystem = false;
    };
  };

  nix = {
   settings = {
     cores = 4;
     max-jobs = 4;
     trusted-users = [ "root" "@wheel" ];
   };
   nixPath = lib.mkForce [];
   extraOptions = ''
     narinfo-cache-negative-ttl = 0
     show-trace = true
     extra-experimental-features = flakes nix-command
   '';
  };

  environment.variables = {
    EDITOR = lib.mkOverride 0 "vim";
    TERM = "xterm-256color";
  };

  users.users.domen = {
    isNormalUser = true;
    createHome = true;
    home = "/home/domen";
    extraGroups = [ "wheel" "docker" "podman" "networkmanager" ];
    shell = "/run/current-system/sw/bin/bash";
  };

  environment.interactiveShellInit = ''
    export PATH="$HOME/bin:$PATH"

    eval "$(devenv hook bash)"

    export BROWSER=chromium

    # check the window size after each command and, if necessary,
    # update the values of LINES and COLUMNS.
    shopt -s checkwinsize

    # Keep this after hooks that modify PROMPT_COMMAND (notably devenv).
    eval "$(${lib.getExe pkgs.zoxide} init bash)"
  '';

  environment.systemPackages = with pkgs; [
    # CLI utilities
    curl
    dos2unix
    fd
    htop
    jq
    lsof
    dust
    gh
    nmap
    psmisc
    pwgen
    ripgrep
    speedtest-cli
    tree
    unzip
    wget
    wgetpaste

    # System tools
    alsa-utils
    extundelete
    fuse
    hdparm
    imagemagick
    inetutils
    rmlint
    sshfs-fuse
    sysstat

    # Development
    cachix
    direnv
    gdb
    gcc
    git-crypt
    gitFull
    gnumake
    nix-diff
    patchelf
    lastpass-cli
    _1password-cli
    _1password-gui
    asciinema
    asciinema-agg

    # Desktop environment
    vim
    xarchiver

    # Browsers
    chromium
    firefox

    # Virtualization
    docker

    # Documentation
    jwhois
    man-pages
    man-pages-posix

    # Unfree software
    signal-desktop
  ];

  hardware.graphics.enable = true;
  services.xserver.videoDrivers = [ "amdgpu" ];

  programs = {
    ssh.startAgent = true;
    gnupg.agent.enable = true;
    bash.completion.enable = true;
    # Atuin no longer bundles bash-preexec; without sourcing it first, the
    # precmd/preexec hooks atuin registers never fire and no history is recorded.
    # Fixed upstream in nixos/modules/programs/atuin.nix (mirrors home-manager's module).
    bash.interactiveShellInit = lib.mkBefore ''
      source ${pkgs.bash-preexec}/share/bash/bash-preexec.sh
    '';
    atuin = {
      enable = true;
      enableBashIntegration = true;
      settings.enter_accept = true;
    };
    zoxide = {
      enable = true;
      # Initialized at the end of environment.interactiveShellInit above.
      enableBashIntegration = false;
    };
    starship.enable = true;
  };
  services.gnome.gcr-ssh-agent.enable = false;

  services.tailscale.enable = true;

  # 1Password
  programs._1password.enable = true;
  programs._1password-gui.enable = true;
  programs._1password-gui.polkitPolicyOwners = [ "domen" ];

  # e-residency
  services.pcscd.enable = true;
  programs.firefox.policies.SecurityDevices.p11-kit-proxy = "${pkgs.p11-kit}/lib/p11-kit-proxy.so";
  programs.firefox.nativeMessagingHosts.packages = [ pkgs.web-eid-app ];
  environment.etc."chromium/native-messaging-hosts/eu.webeid.json".source = "${pkgs.web-eid-app}/share/web-eid/eu.webeid.json";
  environment.etc."opt/chrome/native-messaging-hosts/eu.webeid.json".source = "${pkgs.web-eid-app}/share/web-eid/eu.webeid.json";
  # Tell p11-kit to load/proxy opensc-pkcs11.so, providing all available slots
  # (PIN1 for authentication/decryption, PIN2 for signing).
  environment.etc."pkcs11/modules/opensc-pkcs11".text = ''
    module: ${pkgs.opensc}/lib/opensc-pkcs11.so
  '';

  # TODO: need to hash the password
  #users.mutableUsers = false;

  system.stateVersion = "22.11";

  # TODO: usb backup auto play

  # virtualisation.virtualbox.host.enable = true;
  # users.extraGroups.vboxusers.members = [ "domen" ];

  virtualisation.docker.enable = true;

  # detect location and timezone
  location.provider = "geoclue2";
  services.automatic-timezoned.enable = true;
  # https://en.wikipedia.org/wiki/List_of_tz_database_time_zones
  # time.timeZone = "Atlantic/Canary";

  # chromecast: https://github.com/NixOS/nixpkgs/issues/49630#issuecomment-622498732
  services.avahi.enable = true;

  # See: https://github.com/NixOS/nixpkgs/issues/180175
  systemd.services.NetworkManager-wait-online.enable = false;
 
  services = {
    # Basic system services
    locate.enable = true;
    upower = {
      enable = true;
      usePercentageForPolicy = true;
      percentageCritical = 10;
      percentageAction = 5;
      criticalPowerAction = "Suspend";
      allowRiskyCriticalPowerAction = true;
    };
    thermald.enable = true;
    earlyoom = {
      enable = true;
      extraArgs = [ "--avoid" "(ghostty|claude-code-bun)" ];
    };
    fwupd.enable = true; # firmware updates

    # Security services
    paretosecurity = {
      enable = true;
      trayIcon = true;
    };
    
    # Application services
    cachix-agent.enable = true;
    
    # Backup services
    restic.backups.full = {
      paths = [ "/home/domen/dev" "/etc" "/nix/var" ];
      repository = "s3:https://s3.us-west-002.backblazeb2.com/guava-backup";
      passwordFile = "/etc/restic/password";
      environmentFile = "/etc/restic/b2";
      initialize = true;
      timerConfig = {
        OnCalendar = "03:00";
        RandomizedDelaySec = "3h";
      };
    };
  };
}
