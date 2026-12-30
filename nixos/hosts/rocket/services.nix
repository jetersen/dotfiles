{
  config,
  lib,
  pkgs,
  ...
}:
{
  boot.kernel.sysctl = {
    "fs.inotify.max_user_watches" = 10485760;
    "fs.inotify.max_user_instances" = 8192;
    "fs.inotify.max_queued_events" = 262144;
  };

  # Keep the remote recovery path resident when desktop workloads exhaust memory.
  # Protection must also be allocated at the parent slice.
  systemd.slices.system.sliceConfig.MemoryMin = "1G";
  imports = [
    {
      systemd.services = lib.genAttrs [ "sshd" "tailscaled" "NetworkManager" ] (name: {
        serviceConfig = {
          MemoryMin = if name == "tailscaled" then "512M" else "128M";
          OOMScoreAdjust = -1000;
          ManagedOOMPreference = "omit";
        };
      });
    }
  ];

  # Keep the existing Docker data root for local development.
  virtualisation.docker = {
    enable = true;
    rootless.enable = lib.mkForce false;
    rootless.setSocketVariable = lib.mkForce false;
    autoPrune.enable = false;
  };
  users.users.joseph.extraGroups = [ "docker" ];
  # Limit the desktop builder cache without pruning images, volumes or containers.
  systemd.services.docker-build-cache = {
    startAt = "daily";
    after = [ "docker.service" ];
    unitConfig.ConditionPathIsSocket = "/run/docker.sock";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${config.virtualisation.docker.package}/bin/docker buildx prune --builder default --all --force --max-used-space 40GB";
    };
  };

  # Retain the current cleanup policy; do not create periodic or boot snapshots.
  # Root snapshots live in the separate @nixos-snapshots subvolume.
  systemd.timers.snapper-timeline.enable = false;
  services.snapper = {
    snapshotRootOnBoot = false;
    configs.root = {
      SUBVOLUME = "/";
      FSTYPE = "btrfs";
      SPACE_LIMIT = "0.5";
      FREE_LIMIT = "0.2";
      NUMBER_CLEANUP = true;
      NUMBER_MIN_AGE = 1800;
      NUMBER_LIMIT = "50";
      NUMBER_LIMIT_IMPORTANT = "15";
      TIMELINE_CREATE = false;
      TIMELINE_CLEANUP = true;
      TIMELINE_MIN_AGE = 1800;
      TIMELINE_LIMIT_HOURLY = "5";
      TIMELINE_LIMIT_DAILY = "7";
      TIMELINE_LIMIT_WEEKLY = "0";
      TIMELINE_LIMIT_MONTHLY = "0";
      TIMELINE_LIMIT_YEARLY = "0";
      EMPTY_PRE_POST_CLEANUP = true;
      EMPTY_PRE_POST_MIN_AGE = 1800;
    };
  };
}
