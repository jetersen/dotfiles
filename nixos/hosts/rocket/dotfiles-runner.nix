{ config, pkgs, ... }:
let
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
  sops.secrets = builtins.listToAttrs (
    map (key: {
      name = "forgejo-dotfiles/${key}";
      value.restartUnits = [ "container@dotfiles.service" ];
    }) credentials
  );

  # Bound CI evaluation and Attic upload memory so the desktop stays responsive.
  systemd.services."container@dotfiles".serviceConfig = {
    MemoryHigh = "8G";
    MemoryMax = "12G";
    CPUWeight = 50;
    IOWeight = 50;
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
}
