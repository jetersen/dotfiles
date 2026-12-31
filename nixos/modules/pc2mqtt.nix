{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
lib.mkIf config.dotfiles.pc2mqtt.enable {
  sops.secrets.pc2mqtt-config = {
    sopsFile = ../secrets/pc2mqtt-${config.networking.hostName}.json;
    format = "binary";
    restartUnits = [ "pc2mqtt.service" ];
  };

  systemd.services.pc2mqtt = {
    description = "Home Assistant MQTT power control";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "network-online.target"
      "tailscaled.service"
    ];
    after = [
      "network-online.target"
      "tailscaled.service"
    ];
    path = [
      pkgs.systemd
    ];
    environment = {
      PC2MQTT_CONFIG = "%d/config.json";
      PC2MQTT_STORAGE = "1";
    };
    serviceConfig = {
      ExecStart = "${inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pc2mqtt}/bin/pc2mqtt";
      LoadCredential = "config.json:${config.sops.secrets.pc2mqtt-config.path}";
      Restart = "always";
      RestartSec = 5;
      StateDirectory = "pc2mqtt";
      StateDirectoryMode = "0700";
      RuntimeDirectory = "pc2mqtt";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };
}
