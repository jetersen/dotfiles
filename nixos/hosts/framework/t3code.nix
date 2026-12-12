{ dotfilesPackages, osConfig, ... }:
let
  tailscale = "${osConfig.services.tailscale.package}/bin/tailscale";
  port = "3773";
in
{
  systemd.user.services.t3code = {
    Unit = {
      Description = "T3 Code server";
      X-SwitchMethod = "keep-old";
      StartLimitIntervalSec = 300;
      StartLimitBurst = 5;
    };
    Service = {
      WorkingDirectory = "%h";
      Environment = [
        "T3CODE_HOME=%h/.t3"
        "T3CODE_DISABLE_AUTO_UPDATE=1"
      ];
      ExecStart = "${dotfilesPackages.t3code}/bin/t3 serve --no-browser --host 127.0.0.1 --port ${port}";
      KillMode = "mixed";
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # The laptop can start offline. Let Serve wait and reconnect independently
  # so a late tailnet never delays or restarts the local T3 server.
  systemd.user.services.t3code-serve = {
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
