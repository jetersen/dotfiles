{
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
