{
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    inputs.self.nixosModules.workstation
    inputs.self.nixosModules.desktop
    inputs.self.nixosModules.work
    inputs.self.nixosModules.gaming
    ./hardware-configuration.nix
    ./filesystems.nix
    ./desktop.nix
    ./audio.nix
    ./dictation.nix
    ../../modules/forgejo-homelab-runner.nix
    ../../modules/forgejo-dotfiles-runner.nix
    ./metrics.nix
  ];
  networking.hostName = "rocket";
  dotfiles.agentObservability = {
    enable = true;
    backupRoot = "/media/games/agent-observability/backup";
    mountPoint = "/media/games";
  };
  dotfiles.virtualSpaces.enable = true;
  dotfiles.headlessAgent = {
    netWatchdog.enable = true;
    scopedSudo.enable = true;
  };
  dotfiles.forgejoRunners = {
    homelab.enable = true;
    dotfiles.enable = true;
  };
  dotfiles.dms.sysmonGpuPciId = "0000:03:00.0";
  systemd.services.tailscaled.serviceConfig.StateDirectory = "tailscale-multi-profile";
  # Keep the login keyring encrypted; unlock it separately after desktop login.
  services.displayManager.autoLogin = {
    enable = true;
    user = "joseph";
  };
  # This desktop stays on the homelab LAN; use its local service VIPs directly.
  services.tailscale.extraSetFlags = [ "--accept-routes=false" ];
  nix.settings = {
    # Permit distributed Nix builds from Framework over Tailscale SSH.
    trusted-users = [
      "root"
      "joseph"
    ];
    substituters = [
      "https://cache.lantian.pub/lantian?priority=45"
      "https://cache.xinux.uz?priority=50"
    ];
    trusted-public-keys = [
      "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
      "cache.xinux.uz:BXCrtqejFjWzWEB9YuGB7X2MV4ttBur1N8BkwQRdH+0="
    ];
  };
  boot.kernelPackages =
    inputs.nix-cachyos-kernel.legacyPackages.${pkgs.stdenv.hostPlatform.system}.linuxPackages-cachyos-latest-lto-zen4;
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 5;
  };

  # Match the preserved home/data ownership rather than NixOS's default primary group.
  users.groups.joseph.gid = 1000;
  users.users.joseph.group = "joseph";
  sops.defaultSopsFile = ../../secrets/rocket.yaml;

  system.stateVersion = "26.05";
}
