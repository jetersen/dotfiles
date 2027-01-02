{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.tailscale;
in
{
  # The fork manages both tailnets and captive portals through one daemon.
  networking.networkmanager.settings.connectivity.enabled = false;
  services.tailscale = {
    enable = true;
    package = pkgs.callPackage ../packages/tailscale-multinet.nix { };
    openFirewall = true;
    extraDaemonFlags = [
      "--experimental-multi-profile"
      "--encrypt-state=false"
    ];
    extraSetFlags = [
      "--ssh=true"
      "--operator=joseph"
    ];
  };
  networking.firewall.interfaces.${cfg.interfaceName}.allowedUDPPortRanges = [
    {
      from = 60000;
      to = 61000;
    }
  ];

  # The pinned artifact contains only binaries. NixOS supplies PORT, FLAGS,
  # CLI installation and ordering. Never enroll over missing provisioned state.
  systemd.services.tailscaled = {
    description = "Tailscale node agent";
    after = [ "systemd-resolved.service" ];
    wants = [
      "systemd-resolved.service"
      "NetworkManager-wait-online.service"
    ];
    environment.TS_DISABLE_UPNP = "true";
    path = [
      pkgs.iproute2
      pkgs.iptables
    ];
    serviceConfig = {
      Type = "notify";
      ExecStartPre = "${pkgs.coreutils}/bin/test -s \${STATE_DIRECTORY}/tailscaled.state";
      ExecStart = "${cfg.package}/bin/tailscaled --state=\${STATE_DIRECTORY}/tailscaled.state --statedir=\${STATE_DIRECTORY} --socket=/run/tailscale/tailscaled.sock --port=\${PORT} $FLAGS";
      StateDirectory = lib.mkDefault "tailscale-multi-profile";
      StateDirectoryMode = "0700";
      RuntimeDirectory = "tailscale";
      RuntimeDirectoryMode = "0755";
      TimeoutStopSec = "60s";
    };
  };
}
