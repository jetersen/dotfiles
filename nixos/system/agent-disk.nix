# Reusable Disko layout for dedicated always-on agent hosts:
# ext4 `/` for low-overhead OS/Nix store, dedicated XFS (`reflink=1`) `/var/lib/t3`
# bind-mounted into `~/.t3/{userdata,runtime}` for fast SQLite WAL & disk-full isolation,
# and single XFS (`reflink=1`) `/home` so git worktrees and caches share hardlinks/reflinks.
{
  config,
  lib,
  ...
}:
let
  cfg = config.dotfiles.agentDisk;
  uid = toString config.users.users.joseph.uid;
in
{
  options.dotfiles.agentDisk = {
    device = lib.mkOption {
      type = lib.types.str;
      description = "Persistent /dev/disk/by-id/... path for the agent host disk.";
    };
    swapSize = lib.mkOption {
      type = lib.types.str;
      default = "32G";
      description = "LVM swap volume size.";
    };
    rootSize = lib.mkOption {
      type = lib.types.str;
      default = "100G";
      description = "LVM ext4 root volume size.";
    };
    t3Size = lib.mkOption {
      type = lib.types.str;
      default = "64G";
      description = "LVM XFS volume size reserved for T3 Code SQLite and runtime state.";
    };
  };

  config = {
    assertions = [
      {
        assertion = lib.hasPrefix "/dev/disk/by-id/" cfg.device;
        message = "dotfiles.agentDisk.device must use a persistent /dev/disk/by-id/... path";
      }
    ];

    disko.devices = {
      disk.main = {
        type = "disk";
        inherit (cfg) device;
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "2G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            lvm = {
              size = "100%";
              content = {
                type = "lvm_pv";
                vg = "agent-vg";
              };
            };
          };
        };
      };
      lvm_vg.agent-vg = {
        type = "lvm_vg";
        lvs = {
          root = {
            size = cfg.rootSize;
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
              mountOptions = [ "noatime" ];
            };
          };
          swap = {
            size = cfg.swapSize;
            content.type = "swap";
          };
          t3 = {
            size = cfg.t3Size;
            content = {
              type = "filesystem";
              format = "xfs";
              extraArgs = [
                "-m"
                "reflink=1"
              ];
              mountpoint = "/var/lib/t3";
              mountOptions = [ "noatime" ];
            };
          };
          home = {
            size = "100%FREE";
            content = {
              type = "filesystem";
              format = "xfs";
              extraArgs = [
                "-m"
                "reflink=1"
              ];
              mountpoint = "/home";
              mountOptions = [ "noatime" ];
            };
          };
        };
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/t3/userdata 0700 joseph users -"
      "d /var/lib/t3/runtime 0700 joseph users -"
      "d /home/joseph/.t3 0700 joseph users -"
      "d /home/joseph/.t3/userdata 0700 joseph users -"
      "d /home/joseph/.t3/runtime 0700 joseph users -"
    ];

    fileSystems = {
      "/home/joseph/.t3/userdata" = {
        device = "/var/lib/t3/userdata";
        fsType = "none";
        options = [
          "bind"
          "nofail"
          "x-systemd.requires=/var/lib/t3"
          "x-systemd.before=user@${uid}.service"
        ];
      };
      "/home/joseph/.t3/runtime" = {
        device = "/var/lib/t3/runtime";
        fsType = "none";
        options = [
          "bind"
          "nofail"
          "x-systemd.requires=/var/lib/t3"
          "x-systemd.before=user@${uid}.service"
        ];
      };
    };
  };
}
