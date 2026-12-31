{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    inputs.self.nixosModules.workstation
    inputs.self.nixosModules.desktop
    inputs.self.nixosModules.work
    inputs.self.nixosModules.encrypted-laptop
    inputs.self.nixosModules.secure-boot
    inputs.nixos-hardware.nixosModules.framework-intel-core-ultra-series3
    ./hardware-configuration.nix
  ];

  dotfiles.storage.device = "/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_2TB_S6Z2NJ0W701198W";

  dotfiles.dms = {
    patchScreenIdle = true;
    showBatteryWidget = true;
    sysmonGpuPciId = "0000:00:02.0";
    extraSettings = {
      batteryChargeLimit = 80;
      batteryScaleToChargeLimit = true;
      displayNameMode = "model";
      displayProfileAutoSelect = true;
      networkPreference = "ethernet";
      powerMenuActions = [
        "reboot"
        "logout"
        "poweroff"
        "lock"
        "suspend"
        "restart"
        "hibernate"
      ];
    };
  };

  networking.hostName = "framework";
  services.tailscale = {
    interfaceName = "tailscale-mp";
    extraSetFlags = [ "--accept-routes=true" ];
  };
  systemd.services.tailscaled.serviceConfig.StateDirectory = "tailscale-multi-profile-test";
  systemd.services.tailscaled.environment = {
    TS_EXPERIMENTAL_DNS_FALLBACK_PROBE = "example.org";
    TS_EXPERIMENTAL_DNS_FALLBACK_PRIVATE_DOMAINS = "jetersen.dev";
  };
  # Ethernet and Wi-Fi can share a subnet while Ethernet remains preferred.
  networking.firewall.checkReversePath = "loose";
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.all.arp_announce" = 2;
  };
  boot.kernelPackages = pkgs.linuxPackages_latest;
  dotfiles.storage.swapSize = "72G";
  zramSwap.memoryPercent = 25;
  services.openssh.openFirewall = false;
  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [ 22 ];

  # Offload heavy local Nix builds to Rocket over Tailscale SSH when reachable;
  # fast timeout falls back cleanly to local builds when offline.
  programs.ssh = {
    knownHosts."rocket.rockhopper-bleak.ts.net".publicKeyFile = ../../keys/rocket-host.pub;
    extraConfig = ''
      Host rocket.rockhopper-bleak.ts.net
        ConnectTimeout 5
    '';
  };
  nix = {
    distributedBuilds = true;
    settings.builders-use-substitutes = true;
    buildMachines = [
      {
        hostName = "rocket.rockhopper-bleak.ts.net";
        protocol = "ssh-ng";
        sshUser = "joseph";
        systems = [ "x86_64-linux" ];
        maxJobs = 8;
        speedFactor = 2;
        supportedFeatures = [
          "nixos-test"
          "benchmark"
          "big-parallel"
          "kvm"
        ];
      }
    ];
  };

  # Keep handling the closed laptop from waking it through its touch inputs,
  # and cap battery charging at 80% for mostly-docked use.
  services.udev.extraRules = ''
    ACTION=="add|bind|change", SUBSYSTEM=="i2c", KERNEL=="i2c-CSW1322:*", TEST=="power/wakeup", ATTR{power/wakeup}="disabled"
    ACTION=="add|bind|change", SUBSYSTEM=="i2c", KERNEL=="i2c-PIXA3854:*", TEST=="power/wakeup", ATTR{power/wakeup}="disabled"
    ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT1", TEST=="charge_control_end_threshold", ATTR{charge_control_end_threshold}="80"
  '';
  # Apply to already-bound devices during a configuration switch, too.
  systemd.tmpfiles.rules = [
    "w /sys/bus/i2c/devices/i2c-CSW1322:*/power/wakeup - - - - disabled"
    "w /sys/bus/i2c/devices/i2c-PIXA3854:*/power/wakeup - - - - disabled"
    "w /sys/class/power_supply/BAT1/charge_control_end_threshold - - - - 80"
  ];

  # Goodix can leave fprintd with a suspended device handle mid-verification.
  # These hooks run while user.slice is frozen, before DMS can retry on resume.
  environment.etc."systemd/system-sleep/fprintd".source = pkgs.writeShellScript "fprintd-sleep" ''
    case "$1" in
      pre) ${pkgs.systemd}/bin/systemctl stop fprintd.service ;;
      post) ${pkgs.systemd}/bin/systemctl start fprintd.service ;;
    esac
  '';

  sops.defaultSopsFile = ../../secrets/framework.yaml;
  # Keep the laptop panel defaults out of the shared workstation desktop.
  environment.etc."greetd/niri_overrides.kdl".text = lib.mkAfter ''
    output "eDP-1" { scale 1.5; }
  '';
  home-manager.users.joseph = {
    imports = [
      ./displays.nix
    ];
    dotfiles.prompt.showBattery = true;
    # Reuse the work dock's serial-based names, independent of connector numbering.
    dotfiles.niri.workspaceOutputs = {
      browser = "Dell Inc. DELL P2725D 24CRZ64";
      chat = "Dell Inc. DELL P2725D 24CRZ64";
      music = "Dell Inc. DELL P2725D 3S5S864";
    };
    dotfiles.niri.extraConfig = ''
      spawn-at-startup "slack" "--ozone-platform=wayland"
    '';
  };

  system.stateVersion = "26.05";
}
