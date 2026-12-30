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
  idleUpdate = import ./idle-update.nix { inherit pkgs dotfilesPackages; };
  port = "3773";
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

  config.systemd.user = lib.mkMerge [
    (idleUpdate {
      name = "t3code";
      interval = "5min";
      Unit = {
        Description = "T3 Code server";
        StartLimitIntervalSec = 300;
        StartLimitBurst = 5;
      }
      // cfg.extraUnit;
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
      }
      // cfg.extraService;
    })
    {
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
    }
  ];
}
