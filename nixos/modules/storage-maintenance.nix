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
  worktreePruneScript = pkgs.writeShellScript "git-worktree-prune" ''
    set -eu
    git_root="$HOME/git"
    [ -d "$git_root" ] || exit 0
    for repo in "$git_root"/*; do
      [ -d "$repo/.git" ] || continue
      ${pkgs.git}/bin/git -C "$repo" worktree prune || true
    done
  '';
in
{
  home-manager.users.joseph = {
    systemd.user.services.git-worktree-prune = {
      Unit.Description = "Prune stale Git worktree registrations under ~/git";
      Service = {
        Type = "oneshot";
        ExecStart = "${worktreePruneScript}";
        Nice = 10;
      };
    };
    systemd.user.timers.git-worktree-prune = {
      Unit.Description = "Weekly stale Git worktree cleanup";
      Timer = {
        OnCalendar = "weekly";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };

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
