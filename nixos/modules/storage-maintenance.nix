{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  hasBtrfs = lib.any (fs: fs.fsType == "btrfs") (lib.attrValues config.fileSystems);
  btrfsFilesystems = config.services.btrfs.autoScrub.fileSystems;
  balanceScript = pkgs.writeShellScript "btrfs-filtered-balance" ''
    set -eu
    for fs in ${lib.escapeShellArgs btrfsFilesystems}; do
      ${pkgs.btrfs-progs}/bin/btrfs balance start -dusage=20 -dlimit=20 -musage=20 -mlimit=10 "$fs"
    done
  '';
in
{
  services.btrfs.autoScrub = {
    enable = hasBtrfs;
    interval = "monthly";
    limit = "100M";
  };

  # Persistent timers can catch up after boot; don't start a scrub on battery.
  # The upstream module deduplicates subvolumes and cancels scrubs before sleep.
  systemd.services = lib.optionalAttrs hasBtrfs {
    "btrfs-scrub@".unitConfig.ConditionACPower = true;
    btrfs-balance = {
      description = "Reclaim fragmented Btrfs chunks with bounded filtered balance";
      after = [
        "local-fs.target"
      ]
      ++ map (fs: "btrfs-scrub@${utils.escapeSystemdPath fs}.service") btrfsFilesystems;
      unitConfig.ConditionACPower = true;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = balanceScript;
        Nice = 10;
        IOSchedulingClass = "idle";
      };
    };
  };

  systemd.timers = lib.optionalAttrs hasBtrfs {
    btrfs-balance = {
      description = "Monthly filtered Btrfs chunk balance";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        # Stagger off the 1st-of-month autoScrub window to avoid EBUSY collisions.
        OnCalendar = "*-*-15 03:00:00";
        Persistent = true;
        RandomizedDelaySec = "6h";
      };
    };
  };
}
