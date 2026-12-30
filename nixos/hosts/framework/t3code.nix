{
  dotfilesPackages,
  pkgs,
  osConfig,
  ...
}:
let
  tailscale = "${osConfig.services.tailscale.package}/bin/tailscale";
  t3Service = import ../../home/t3code.nix { inherit pkgs dotfilesPackages; };
  port = "3773";
in
{
  systemd.user = pkgs.lib.mkMerge [
    (t3Service {
      execArgs = "--no-browser --host 127.0.0.1 --port ${port}";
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
