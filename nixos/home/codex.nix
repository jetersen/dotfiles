{ dotfilesPackages, pkgs, ... }:
let
  codex = "${dotfilesPackages.codex}/bin/codex";
  python = pkgs.python3.withPackages (p: [ p.websocket-client ]);
in
{
  home.packages = [
    dotfilesPackages.codex
    pkgs.bubblewrap
  ];

  # Use the CLI's standard local socket. T3 launches its own stdio server.
  systemd.user.services.codex = {
    Unit = {
      Description = "Codex local app server";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      ExecStart = "${codex} app-server --listen unix://";
      WorkingDirectory = "%h";
      Restart = "always";
      RestartSec = 15;
      KillMode = "mixed";
      UMask = "0077";
    };
    Install.WantedBy = [ "default.target" ];
  };

  systemd.user.services.codex-idle-update = {
    Unit.Description = "Apply staged Codex updates between turns";
    Service = {
      Type = "oneshot";
      ExecStart = "${python}/bin/python3 ${./codex-idle-update.py} ${codex}";
      TimeoutStartSec = 30;
    };
  };
  systemd.user.timers.codex-idle-update = {
    Timer = {
      OnBootSec = "1min";
      OnUnitInactiveSec = "1min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
