{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.agentObservability;
in
{
  options.dotfiles.agentObservability = {
    enable = lib.mkEnableOption "daily encrypted agent session backups and metrics";
    backupRoot = lib.mkOption {
      type = lib.types.str;
      default = "/home/joseph/.local/state/agent-observability/backup";
      description = "Local staging, cache and Kopia repository config directory.";
    };
    mountPoint = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional mount point required before running the backup service.";
    };
    s3Prefix = lib.mkOption {
      type = lib.types.str;
      default = "agents/${config.networking.hostName}/";
      description = "S3 object prefix inside the Kopia bucket for this host.";
    };
    varlockDirectory = lib.mkOption {
      type = lib.types.str;
      default = "/home/joseph/git/iac";
      description = "Working directory containing the varlock schema for BACKUP_* secrets.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkgs.kopia ];

    home-manager.users.joseph =
      {
        dotfilesPackages,
        ...
      }:
      let
        backup = pkgs.writeShellApplication {
          name = "agent-backup";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.kopia
            pkgs.curl
            dotfilesPackages.session-tools
          ];
          text = builtins.readFile ./agent-observability/backup.sh;
        };
      in
      {
        systemd.user.services.agent-backup = {
          Unit = {
            Description = "Encrypted offsite agent sessions and consistent T3 database backup";
            After = [ "network-online.target" ];
            X-SwitchMethod = "keep-old";
          }
          // lib.optionalAttrs (cfg.mountPoint != null) {
            ConditionPathIsMountPoint = cfg.mountPoint;
          };
          Service = {
            Type = "oneshot";
            UMask = "0077";
            CPUWeight = 20;
            IOWeight = 20;
            WorkingDirectory = cfg.varlockDirectory;
            Environment = [
              "BACKUP_S3_CONFIGURED=true"
              "BACKUP_ROOT=${cfg.backupRoot}"
              "BACKUP_S3_PREFIX=${cfg.s3Prefix}"
              "BACKUP_HOST=${config.networking.hostName}"
            ]
            # Desktop profiles already provide a pass-cli wrapper using the login keyring.
            ++ lib.optional (
              !config.dotfiles.desktop.enable
            ) "PATH=${pkgs.proton-pass-cli}/bin:/run/current-system/sw/bin";
            ExecStart = "${dotfilesPackages.varlock}/bin/varlock run --filter BACKUP_* -- ${lib.getExe backup}";
            MemoryHigh = "3G";
            MemoryMax = "4G";
            TimeoutStartSec = "2h";
          };
        };
        systemd.user.timers.agent-backup = {
          Unit.Description = "Back up agent session history";
          Timer = {
            OnCalendar = "daily";
            Persistent = true;
            RandomizedDelaySec = "30min";
          };
          Install.WantedBy = [ "timers.target" ];
        };
      };
  };
}
