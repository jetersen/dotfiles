{ pkgs, dotfilesPackages }:
{
  execArgs,
  homeDir ? "%h",
  extraUnit ? { },
  extraService ? { },
}:
let
  idleUpdate = import ./idle-update.nix { inherit pkgs dotfilesPackages; };
in
idleUpdate {
  name = "t3code";
  interval = "5min";
  Unit = {
    Description = "T3 Code server";
    StartLimitIntervalSec = 300;
    StartLimitBurst = 5;
  }
  // extraUnit;
  Service = {
    WorkingDirectory = "%h";
    Environment = [
      "T3CODE_HOME=${homeDir}/.t3"
      "T3CODE_DISABLE_AUTO_UPDATE=1"
      "DOCKER_HOST=unix://%t/docker.sock"
    ];
    ExecStart = "${dotfilesPackages.t3code}/bin/t3 serve ${execArgs}";
    KillMode = "mixed";
    Restart = "always";
    RestartSec = 5;
  }
  // extraService;
}
