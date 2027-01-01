{
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    inputs.self.nixosModules.workstation
    inputs.self.nixosModules.work
    inputs.self.nixosModules.agent-disk
    ../../modules/forgejo-homelab-runner.nix
    ../../modules/forgejo-dotfiles-runner.nix
    ./hardware-configuration.nix
  ];

  networking.hostName = "mini";

  dotfiles = {
    pc2mqtt.enable = false;
    headlessAgent.enable = true;
    virtualSpaces.enable = true;
    agentObservability.enable = true;
    forgejoRunners = {
      homelab.enable = true;
      dotfiles = {
        enable = true;
        memoryHigh = "16G";
        memoryMax = "24G";
      };
    };
    agentDisk = {
      device = "/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_2TB_S6Z2NU0XA27738X";
      rootSize = "120G";
      t3Size = "64G";
      swapSize = "32G";
    };
  };

  # Enable GPU render nodes (/dev/dri/renderD*) for virtual-spaces WebGL/Chromium/Unity.
  hardware.graphics.enable = true;

  # Homelab LAN host; use local service VIPs directly rather than tailnet subnet routes.
  services.tailscale.extraSetFlags = [ "--accept-routes=false" ];

  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 5;
  };

  nix.settings.trusted-users = [
    "root"
    "joseph"
  ];

  sops.defaultSopsFile = ../../secrets/mini.yaml;

  system.stateVersion = "26.05";
}
