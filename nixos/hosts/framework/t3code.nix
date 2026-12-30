{
  dotfilesPackages,
  pkgs,
  osConfig,
  ...
}:
let
  tailscale = "${osConfig.services.tailscale.package}/bin/tailscale";
  idleUpdate = import ../../home/idle-update.nix { inherit pkgs dotfilesPackages; };
  port = "3773";
in
{
  systemd.user = pkgs.lib.mkMerge [
    (idleUpdate {
      name = "t3code";
      interval = "5min";
      Unit = {
        Description = "T3 Code server";
        StartLimitIntervalSec = 300;
        StartLimitBurst = 5;
      };
      Service = {
        WorkingDirectory = "%h";
        Environment = [
          "T3CODE_HOME=%h/.t3"
          "T3CODE_DISABLE_AUTO_UPDATE=1"
          "DOCKER_HOST=unix://%t/docker.sock"
        ];
        ExecStart = "${dotfilesPackages.t3code}/bin/t3 serve --no-browser --host 127.0.0.1 --port ${port}";
        KillMode = "mixed";
        Restart = "always";
        RestartSec = 5;
      };
    })
    {
      # The laptop can start offline. Let Serve wait and reconnect independently
      # so a late tailnet never delays or restarts the local T3 server.
      services.t3code-serve = {
        Unit = {
          Description = "T3 Code HTTPS on the tailnet";
          After = [ "t3code.service" ];
          BindsTo = [ "t3code.service" ];
          PartOf = [ "t3code.service" ];
        };
        Service = {
          ExecStartPre = "${tailscale} wait --timeout=60s";
          ExecStart = "${tailscale} serve --https=443 http://127.0.0.1:${port}";
          Restart = "always";
          RestartSec = 15;
        };
        Install.WantedBy = [ "t3code.service" ];
      };
    }
  ];
}
