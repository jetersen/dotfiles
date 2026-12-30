{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ../../modules/pc2mqtt.nix
    inputs.self.nixosModules.workstation
    inputs.self.nixosModules.gaming
    ./hardware-configuration.nix
    ./filesystems.nix
    ./desktop.nix
    ./audio.nix
    ./dictation.nix
    ./services.nix
    ./runner.nix
    ./dotfiles-runner.nix
    ./user-services.nix
    ./agent-observability.nix
    ./metrics.nix
  ];
  home-manager.backupFileExtension = "pre-nixos";
  networking.hostName = "rocket";
  systemd.services.tailscaled.serviceConfig.StateDirectory = "tailscale-multi-profile";
  # Keep the login keyring encrypted; unlock it separately after desktop login.
  services.displayManager.autoLogin = {
    enable = true;
    user = "joseph";
  };
  # This desktop stays on the homelab LAN; use its local service VIPs directly.
  services.tailscale.extraSetFlags = [ "--accept-routes=false" ];
  nix.settings = {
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
  boot.loader.efi.canTouchEfiVariables = true;
  # Hide the menu; hold Space at startup to select an older NixOS generation.
  boot.loader.timeout = 0;

  # Match the preserved home/data ownership rather than NixOS's default primary group.
  users.groups.joseph.gid = 1000;
  users.users.joseph = {
    uid = 1000;
    group = "joseph";
    hashedPasswordFile = config.sops.secrets.joseph-password.path;
  };
  users.mutableUsers = false;
  sops.defaultSopsFile = ../../secrets/rocket.yaml;
  sops.secrets.joseph-password.neededForUsers = true;

  system.stateVersion = "26.05";
}
