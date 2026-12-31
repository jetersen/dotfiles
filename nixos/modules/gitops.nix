{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  pc2mqttEnabled = config.dotfiles.pc2mqtt.enable;
  pc2mqtt = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pc2mqtt;
  pending = "/var/lib/pc2mqtt/upgrade-pending";
  startUpgrade = "${pkgs.systemd}/bin/systemctl --no-block start nixos-upgrade.service";
  deploy = "${
    inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.workstation-tools
  }/bin/workstation-deploy";
  cacheNetrc = config.sops.secrets.nix-cache-netrc.path;
in
{
  sops.secrets.nix-cache-netrc = {
    owner = "joseph";
    mode = "0600";
  };

  nix.settings = {
    substituters = [ "https://nix-cache.jetersen.dev/workstations?priority=41" ];
    trusted-public-keys = [ "workstations:DVP/4iu54FicWbjvEU44a+Y7izu351Ty7+fbvaiNFas=" ];
    netrc-file = config.sops.secrets.nix-cache-netrc.path;
    # Cache negative lookups briefly for interactive builds; nixos-upgrade sets 0.
    narinfo-cache-negative-ttl = 60;
  };

  # Bind the deployment identity to the signed system output.
  system.systemBuilderCommands = ''
    printf '%s %s\n' ${
      lib.escapeShellArg (inputs.self.rev or "dirty")
    } ${lib.escapeShellArg config.networking.hostName} > "$out/deployment-id"
  '';

  system.autoUpgrade = {
    enable = true;
    flake = "git+https://forgejo.jetersen.dev/jetersen/dotfiles.git?ref=main#${config.networking.hostName}";
    upgrade = false;
    flags = [ "--no-write-lock-file" ];
    operation = "switch";
    allowReboot = false;
    dates = "daily";
    persistent = true;
  };

  # pc2mqtt passes systemctl arguments. Only the pending marker is needed here.
  systemd.services.pc2mqtt = lib.mkIf pc2mqttEnabled {
    environment.PC2MQTT_UPDATE_COMMAND = toString (
      pkgs.writeShellScript "queue-nixos-upgrade" ''
        exec ${pkgs.coreutils}/bin/touch ${pending}
      ''
    );
  };

  # systemd rechecks PathExists when the service finishes. Consume the marker
  # before fetching main so requests during the upgrade trigger one more run.
  systemd.paths.nixos-upgrade = lib.mkIf pc2mqttEnabled {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathExists = pending;
  };

  systemd.services.nixos-upgrade = {
    path = [ pkgs.gitMinimal ];
    script = lib.mkForce ''
      ${deploy} upgrade \
        --flake ${lib.escapeShellArg "git+https://forgejo.jetersen.dev/jetersen/dotfiles.git?ref=main"} \
        --host ${lib.escapeShellArg config.networking.hostName} \
        --rebuild ${config.system.build.nixos-rebuild}/bin/nixos-rebuild \
        ${lib.concatMapStringsSep " " (
          name: "--retry-failed-unit ${lib.escapeShellArg "home-manager-${name}.service"}"
        ) (builtins.attrNames config.home-manager.users)}
    '';
    environment.NIX_CONFIG = ''
      always-allow-substitutes = true
      narinfo-cache-negative-ttl = 0
      # A missing cached package must fail the upgrade instead of compiling here.
      max-jobs = 0
      builders =
      cores = 4
      fallback = false
    '';
    serviceConfig = {
      TimeoutStartSec = "6h";
    }
    // lib.optionalAttrs pc2mqttEnabled {
      ExecStartPre = "${pkgs.coreutils}/bin/rm -f ${pending}";
      StateDirectory = "pc2mqtt";
      StateDirectoryMode = "0700";
      ExecStopPost = "${pc2mqtt}/bin/pc2mqtt --report-update-result";
    };
  };

  # Retention remains bounded on Attic. Touch the NAR endpoints for generations
  # still installed here; narinfo queries alone do not renew Attic's access time.
  systemd.services.nixos-cache-retention = {
    description = "Refresh cached binaries for installed NixOS generations";
    after = [
      "network-online.target"
      "nix-gc.service"
      "nix-optimise.service"
      "nixos-upgrade.service"
    ];
    wants = [ "network-online.target" ];
    # An upgrade can activate a new unit definition while retention is running.
    restartIfChanged = false;
    path = [ config.nix.package ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${deploy} refresh --netrc ${cacheNetrc}";
      TimeoutStartSec = "15min";
      Nice = 10;
      CPUWeight = 10;
      IOWeight = 10;
    };
  };
  systemd.timers.nixos-cache-retention = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  networking.networkmanager.dispatcherScripts = [
    {
      source = pkgs.writeShellScript "nixos-network-upgrade" ''
        case "$2" in
          up)
            ${startUpgrade}
            ;;
        esac
      '';
    }
  ];
  powerManagement.resumeCommands = startUpgrade;
}
