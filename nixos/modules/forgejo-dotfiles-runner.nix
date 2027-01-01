{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.forgejoRunners.dotfiles;
  runnerConfig = (pkgs.formats.yaml { }).generate "dotfiles-runner.yaml" {
    runner = {
      labels = [ "dotfiles-nix:host" ];
      timeout = "90m";
      shutdown_timeout = "10m";
    };
    cache.enabled = false;
  };
  credentials = [
    "uuid"
    "token"
  ];
in
{
  options.dotfiles.forgejoRunners.dotfiles = {
    enable = lib.mkEnableOption "Forgejo systemd-nspawn NixOS CI runner for jetersen/dotfiles";
    memoryHigh = lib.mkOption {
      type = lib.types.str;
      default = "8G";
      description = "Soft memory throttling threshold for container@dotfiles.";
    };
    memoryMax = lib.mkOption {
      type = lib.types.str;
      default = "12G";
      description = "Hard memory ceiling for container@dotfiles.";
    };
    cpuWeight = lib.mkOption {
      type = lib.types.ints.positive;
      default = 50;
      description = "CPU weight for container@dotfiles.";
    };
    ioWeight = lib.mkOption {
      type = lib.types.ints.positive;
      default = 50;
      description = "IO weight for container@dotfiles.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = builtins.listToAttrs (
      map (key: {
        name = "forgejo-dotfiles/${key}";
        value.restartUnits = [ "container@dotfiles.service" ];
      }) credentials
    );

    # Bound CI evaluation and Attic upload memory so host workloads stay responsive.
    systemd.services."container@dotfiles".serviceConfig = {
      MemoryHigh = cfg.memoryHigh;
      MemoryMax = cfg.memoryMax;
      CPUWeight = cfg.cpuWeight;
      IOWeight = cfg.ioWeight;
      OOMScoreAdjust = 300;
    };

    # nspawn provides the read-only store, host daemon and per-container GC roots.
    containers.dotfiles = {
      autoStart = true;
      privateUsers = "pick";
      extraFlags = map (
        key: "--load-credential=${key}:${config.sops.secrets."forgejo-dotfiles/${key}".path}"
      ) credentials;
      config = {
        nixpkgs.pkgs = pkgs;
        system.stateVersion = "26.05";
        users.groups.runner = { };
        users.users.runner = {
          isSystemUser = true;
          group = "runner";
        };
        systemd.tmpfiles.rules = [ "d /nix/var/nix/gcroots/dotfiles 0750 runner runner -" ];
        # Reset the workspace, HOME and job credentials after every assignment.
        systemd.services.dotfiles-runner = {
          wantedBy = [ "multi-user.target" ];
          path = with pkgs; [
            bash
            coreutils
            gawk
            gitMinimal
            nix
          ];
          environment = {
            HOME = "/run/dotfiles";
            XDG_CACHE_HOME = "/var/cache/dotfiles";
            CI_GCROOTS = "/nix/var/nix/gcroots/dotfiles";
            NIX_REMOTE = "daemon";
          };
          serviceConfig = {
            User = "runner";
            RuntimeDirectory = "dotfiles";
            WorkingDirectory = "/run/dotfiles";
            CacheDirectory = "dotfiles";
            LoadCredential = credentials;
            PrivateTmp = true;
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ "/nix/var/nix/gcroots/dotfiles" ];
            Restart = "always";
            RestartSec = 2;
            UMask = "0077";
          };
          script = ''
            exec ${pkgs.forgejo-runner}/bin/forgejo-runner --config ${runnerConfig} one-job --wait \
              --url https://forgejo.jetersen.dev --uuid "$(cat "$CREDENTIALS_DIRECTORY/uuid")" \
              --token-url "file:$CREDENTIALS_DIRECTORY/token"
          '';
        };
      };
    };
  };
}
