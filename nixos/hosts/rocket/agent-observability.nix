{ pkgs, ... }:
{
  home-manager.users.joseph =
    {
      config,
      lib,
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
      home.packages = [ pkgs.kopia ];
      systemd.user.services.agent-backup = {
        Unit = {
          ConditionPathIsMountPoint = "/media/games";
          Description = "Encrypted offsite agent sessions and consistent T3 database backup";
          After = [ "network-online.target" ];
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "oneshot";
          UMask = "0077";
          CPUWeight = 20;
          IOWeight = 20;
          WorkingDirectory = "${config.home.homeDirectory}/git/homelab";
          Environment = [
            "BACKUP_S3_CONFIGURED=true"
          ];
          ExecStart = "${dotfilesPackages.varlock}/bin/varlock run --filter BACKUP_* -- ${lib.getExe backup}";
          MemoryHigh = "3G";
          MemoryMax = "4G";
          TimeoutStartSec = "2h";
        };
      };
      systemd.user.timers.agent-backup = {
        Unit.Description = "Back up agent session history";
        Timer = {
          OnBootSec = "10min";
          OnUnitInactiveSec = "6h";
          RandomizedDelaySec = "5min";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
}
