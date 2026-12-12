{ dotfilesPackages, pkgs, ... }:
let
  codex = "${dotfilesPackages.codex}/bin/codex";
  idleUpdate = import ./idle-update.nix { inherit pkgs dotfilesPackages; };
in
{
  home.packages = [
    dotfilesPackages.codex
    pkgs.bubblewrap
  ];

  # Use the CLI's standard local socket. T3 launches its own stdio server.
  systemd.user = idleUpdate {
    name = "codex";
    interval = "1min";

    Unit = {
      Description = "Codex local app server";
    };
    Service = {
      ExecStart = "${codex} app-server --listen unix://";
      WorkingDirectory = "%h";
      Restart = "always";
      RestartSec = 15;
      KillMode = "mixed";
      UMask = "0077";
    };
  };
}
