{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
{
  nixpkgs.config.allowUnfree = true;
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    # Buffer larger NAR downloads (e.g. Proton, AppImages) and guard host disks.
    download-buffer-size = 64 * 1024 * 1024;
    min-free = 20 * 1024 * 1024 * 1024;
    max-free = 40 * 1024 * 1024 * 1024;
  };
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };
  documentation.doc.enable = false;
  documentation.info.enable = false;
  documentation.nixos.enable = false;
  documentation.man.cache.enable = false;
  boot.loader = {
    efi.canTouchEfiVariables = lib.mkDefault true;
    # Hide the menu; hold Space at startup to select a rollback generation.
    timeout = lib.mkDefault 0;
  };
  boot.kernelParams = [ "zswap.enabled=0" ];
  boot.kernel.sysctl = {
    "fs.inotify.max_user_watches" = 10485760;
    "fs.inotify.max_user_instances" = 8192;
    "fs.inotify.max_queued_events" = 262144;
    "vm.max_map_count" = 1048576;
    "kernel.panic" = 10;
    "kernel.panic_on_oops" = 1;
  };
  systemd.settings.Manager.DefaultLimitNOFILE = "65536:1048576";
  systemd.user.settings.Manager.DefaultLimitNOFILE = "65536:1048576";
  security.pam.loginLimits = [
    {
      domain = "*";
      type = "soft";
      item = "nofile";
      value = "65536";
    }
    {
      domain = "*";
      type = "hard";
      item = "nofile";
      value = "1048576";
    }
  ];
  zramSwap = {
    enable = true;
    priority = lib.mkDefault 100;
  };
  # Keep the remote recovery path resident when desktop workloads exhaust memory.
  # Protection must also be allocated at the parent slice.
  systemd.slices.system.sliceConfig.MemoryMin = "1G";
  # Bound system history while retaining recent rollbacks and the booted system.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    randomizedDelaySec = "1h";
  };
  systemd.services = {
    nix-gc.preStart = ''
      ${
        inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.workstation-tools
      }/bin/workstation-deploy prune --nix-env ${config.nix.package}/bin/nix-env
    '';
  }
  // lib.genAttrs [ "sshd" "tailscaled" "NetworkManager" ] (name: {
    serviceConfig = {
      MemoryMin = if name == "tailscaled" then "512M" else "128M";
      OOMScoreAdjust = -1000;
      ManagedOOMPreference = "omit";
    };
  });

  time.timeZone = "Europe/Copenhagen";
  i18n.defaultLocale = "en_DK.UTF-8";
  i18n.extraLocaleSettings = {
    LC_NUMERIC = "en_IE.UTF-8";
    LC_TIME = "en_IE.UTF-8";
    LC_MONETARY = "en_IE.UTF-8";
    LC_MEASUREMENT = "en_IE.UTF-8";
    LC_PAPER = "en_IE.UTF-8";
  };
  console.keyMap = "dk-latin1";

  networking.networkmanager.enable = true;
  networking.networkmanager.dns = "systemd-resolved";
  services.resolved = {
    enable = true;
    settings.Resolve.LLMNR = "false";
  };
  services.envfs.enable = true;
  services.fwupd.enable = true;
  services.fstrim.enable = true;

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  programs.ssh.knownHosts.truenas.publicKeyFile = ../keys/truenas-host.pub;

  programs.fish.enable = true;
  programs.localsend.enable = true;
  programs.mosh = {
    enable = true;
    openFirewall = false;
  };
  users.mutableUsers = false;
  users.users.joseph = {
    uid = 1000;
    isNormalUser = true;
    linger = true;
    description = "Joseph Petersen";
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    shell = pkgs.bash;
    hashedPasswordFile = config.sops.secrets.joseph-password.path;
    openssh.authorizedKeys.keyFiles = [ ../keys/joseph.pub ];
  };
  users.users.root.openssh.authorizedKeys.keyFiles = [ ../keys/joseph.pub ];

  # Each host decrypts its secrets with its own persistent SSH host key.
  # Never put private keys or plaintext secrets in Nix expressions or the store.
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  sops.gnupg.sshKeyPaths = [ ];
  sops.secrets.joseph-password.neededForUsers = true;

  environment.systemPackages = with pkgs; [
    age
    btop
    bubblewrap
    curl
    dnsutils
    eza
    fd
    file
    ghostty.terminfo
    git
    gnupg
    jq
    kitty.terminfo
    neovim
    openssl
    pciutils
    psmisc
    ripgrep
    sops
    sqlite
    ssh-to-age
    unzip
    usbutils
    xxd
    zip
  ];
}
