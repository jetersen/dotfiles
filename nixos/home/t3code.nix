{
  config,
  dotfilesPackages,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.t3code;
  tailscale = "${osConfig.services.tailscale.package}/bin/tailscale";
  updater = lib.getExe dotfilesPackages.agent-idle-update;
  port = "3773";
  serviceUnit = {
    Description = "T3 Code server";
    StartLimitIntervalSec = 300;
    StartLimitBurst = 5;
  }
  // cfg.extraUnit
  // {
    X-SwitchMethod = "keep-old";
  };
  baseEnvironment = [
    "T3CODE_HOME=%h/.t3"
    "T3CODE_DISABLE_AUTO_UPDATE=1"
    "DOCKER_HOST=unix://%t/docker.sock"
  ]
  ++ lib.optional (
    config.home.sessionVariables ? GOCACHE
  ) "GOCACHE=${config.home.sessionVariables.GOCACHE}";
  serviceConfig = {
    WorkingDirectory = "%h";
    ExecStart = "${dotfilesPackages.t3code}/bin/t3 serve --no-browser --host 127.0.0.1 --port ${port}";
    KillMode = "mixed";
    Restart = "always";
    RestartSec = 5;
  }
  // cfg.extraService
  // {
    Environment = baseEnvironment ++ (cfg.extraService.Environment or [ ]);
  };
  # systemd shows the loaded unit even while its previous invocation is running.
  revision = builtins.hashString "sha256" (builtins.toJSON { inherit serviceUnit serviceConfig; });
  marker = "T3CODE_NIX_UNIT_REVISION=${revision}";
in
{
  options.dotfiles.t3code = {
    extraUnit = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Extra systemd Unit settings for t3code.service.";
    };
    extraService = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Extra systemd Service settings for t3code.service.";
    };
  };

  config.systemd.user = {
    services.t3code = {
      Unit = serviceUnit;
      Service = serviceConfig // {
        Environment = serviceConfig.Environment ++ [ marker ];
      };
      Install.WantedBy = [ "default.target" ];
    };
    services.t3code-idle-update = {
      Unit.Description = "Apply staged updates to T3 Code server when idle";
      Service = {
        Type = "oneshot";
        Environment = [ "PATH=${pkgs.systemd}/bin" ];
        ExecStart = "${updater} t3code ${marker}";
        TimeoutStartSec = 30;
      };
    };
    timers.t3code-idle-update = {
      Timer = {
        OnBootSec = "1min";
        OnUnitInactiveSec = "5min";
      };
      Install.WantedBy = [ "timers.target" ];
    };
    # Keep the local T3 server independent of Tailscale so offline starts or
    # tailnet reconnects never delay or restart active agent sessions.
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
  };
}
