{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.forgejoRunners.homelab;
  user = "homelab-ci";
  socket = "/run/ci-podman.sock";
  image = "forgejo.jetersen.dev/jetersen/homelab/runner-job:1.25.0@sha256:90d78dc9c5dbb2f068ebbf410918acf74f31e20248d95fd94a88d46d98eb3b13";
  # Podman expects a digest reference without the Renovate version tag.
  pinned = builtins.concatStringsSep "" (builtins.match "([^:]+):[^@]+(@sha256:.*)" image);
  labels = [
    "linux-docker"
    "runner-${config.networking.hostName}"
  ]
  ++ cfg.extraLabels;
  runnerConfig = (pkgs.formats.yaml { }).generate "homelab-runner.yaml" {
    runner = {
      inherit (cfg) capacity;
      timeout = "90m";
      shutdown_timeout = "10m";
      # Forgejo uses the same executor protocol for Docker and Podman.
      labels = map (name: "${name}:docker://${pinned}") labels;
    };
    cache.enabled = false;
    container = {
      docker_host = "automount";
      force_pull = true;
    };
  };
in
{
  options.dotfiles.forgejoRunners.homelab = {
    enable = lib.mkEnableOption "Forgejo rootless Podman CI runner for jetersen/homelab";
    capacity = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = "Maximum concurrent jobs for the homelab runner.";
    };
    memoryMax = lib.mkOption {
      type = lib.types.str;
      default = "16G";
      description = "Hard memory ceiling for the isolated CI Podman daemon.";
    };
    memorySwapMax = lib.mkOption {
      type = lib.types.str;
      default = "8G";
      description = "Swap ceiling for the isolated CI Podman daemon.";
    };
    extraLabels = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Additional Forgejo runner labels mapped to the pinned runner-job image.";
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.containers.enable = true;
    users.groups.${user} = { };
    users.users.${user} = {
      isSystemUser = true;
      group = user;
      home = "/var/lib/${user}";
      createHome = true;
      autoSubUidGidRange = true;
      linger = true;
    };

    # Existing trusted workflows use the Docker API. Give them only this
    # rootless engine, separate from the desktop and the runner credentials.
    systemd.sockets.ci-podman.socketConfig = {
      ListenStream = socket;
      SocketUser = user;
      SocketGroup = user;
      SocketMode = "0660";
    };
    systemd.services.ci-podman = {
      # Podman delegates its rootless network process to the user manager.
      after = [ "linger-users.service" ];
      script = ''
        export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
        exec ${pkgs.podman}/bin/podman --cgroup-manager=cgroupfs system service --time=0
      '';
      environment = {
        HOME = "/var/lib/${user}";
        XDG_RUNTIME_DIR = "/run/${user}";
      };
      # Let Netavark start aardvark directly. Its private /run hides the
      # user manager socket that systemd-run would need.
      path = lib.mkForce [
        "/run/wrappers"
        pkgs.coreutils
        pkgs.podman
      ];
      serviceConfig = {
        User = user;
        RuntimeDirectory = user;
        RuntimeDirectoryMode = "0700";
        Delegate = true;
        MemoryMax = cfg.memoryMax;
        MemorySwapMax = cfg.memorySwapMax;
      };
    };

    systemd.services.ci-image-prune = {
      startAt = "weekly";
      requires = [ "ci-podman.socket" ];
      after = [ "ci-podman.socket" ];
      serviceConfig = {
        Type = "oneshot";
        User = user;
        ExecStart = "${pkgs.podman}/bin/podman --remote --url=unix://${socket} image prune --force --all --filter until=720h";
      };
    };

    sops.secrets."forgejo-homelab/uuid" = { };
    sops.secrets."forgejo-homelab/token" = { };
    systemd.services.homelab-runner = {
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "ci-podman.socket"
      ];
      requires = [ "ci-podman.socket" ];
      path = [ pkgs.gitMinimal ];
      environment = {
        DOCKER_HOST = "unix://${socket}";
        HOME = "/var/lib/homelab-runner";
      };
      serviceConfig = {
        DynamicUser = true;
        SupplementaryGroups = [ user ];
        StateDirectory = "homelab-runner";
        WorkingDirectory = "/var/lib/homelab-runner";
        LoadCredential = [
          "uuid:${config.sops.secrets."forgejo-homelab/uuid".path}"
          "token:${config.sops.secrets."forgejo-homelab/token".path}"
        ];
        Restart = "always";
        RestartSec = 10;
        TimeoutStopSec = 660;
        UMask = "0077";
      };
      script = ''
        exec ${pkgs.forgejo-runner}/bin/forgejo-runner --config ${runnerConfig} daemon \
          --url https://forgejo.jetersen.dev --uuid "$(cat "$CREDENTIALS_DIRECTORY/uuid")" \
          --token-url "file:$CREDENTIALS_DIRECTORY/token"
      '';
    };
  };
}
