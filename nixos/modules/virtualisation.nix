{
  config,
  lib,
  pkgs,
  ...
}:
{
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      package = pkgs.qemu_kvm;
      runAsRoot = false;
      swtpm.enable = true;
      vhostUserPackages = [ pkgs.virtiofsd ];
    };
  };
  programs.virt-manager.enable = true;
  virtualisation.spiceUSBRedirection.enable = true;
  users.users.joseph.extraGroups = [
    "libvirtd"
    "kvm"
  ];
  # Use libvirt's standard NAT network for new local VMs.
  systemd.tmpfiles.rules = [
    "L+ /var/lib/libvirt/qemu/networks/autostart/default.xml - - - - ../default.xml"
  ];

  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };
  # Propagate DOCKER_HOST into systemd --user services and non-login agent shells.
  environment.etc."environment.d/60-docker-rootless.conf" =
    lib.mkIf
      (
        config.virtualisation.docker.rootless.enable
        && config.virtualisation.docker.rootless.setSocketVariable
      )
      {
        text = ''
          DOCKER_HOST=''${DOCKER_HOST:-unix://''${XDG_RUNTIME_DIR}/docker.sock}
        '';
      };
  # Exclude system users like greetd's greeter, which have no subuid ranges.
  systemd.user.services.docker = lib.mkIf config.virtualisation.docker.rootless.enable {
    unitConfig.ConditionUser = lib.mkForce "!@system";
  };
  # Limit rootless builder cache without pruning images, volumes or containers.
  systemd.user.services.docker-build-cache = lib.mkIf config.virtualisation.docker.rootless.enable {
    description = "Prune rootless Docker build cache above 40GB";
    after = [ "docker.service" ];
    unitConfig = {
      ConditionUser = "!@system";
      ConditionPathIsSocket = "%t/docker.sock";
    };
    serviceConfig = {
      Type = "oneshot";
      Environment = "DOCKER_HOST=unix://%t/docker.sock";
      ExecStart = "${config.virtualisation.docker.rootless.package}/bin/docker buildx prune --builder default --all --force --max-used-space 40GB";
    };
  };
  systemd.user.timers.docker-build-cache = lib.mkIf config.virtualisation.docker.rootless.enable {
    description = "Weekly rootless Docker build cache prune";
    wantedBy = [ "timers.target" ];
    unitConfig.ConditionUser = "!@system";
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };
}
