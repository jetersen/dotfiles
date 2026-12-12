{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  pc2mqtt = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pc2mqtt;
  startUpgrade = "${pkgs.systemd}/bin/systemctl --no-block start nixos-upgrade.service";
  cachePolicy = pkgs.writeScriptBin "nixos-cache-policy" ''
    #!${pkgs.python3}/bin/python3
    ${builtins.readFile ../ci/cache-policy.py}
  '';
  cacheNetrc = config.sops.secrets.nix-cache-netrc.path;
in
{
  sops.secrets.nix-cache-netrc = {
    owner = "joseph";
    mode = "0600";
  };

  nix.settings = {
    substituters = [ "https://nix-cache.jetersen.dev/workstations" ];
    trusted-public-keys = [ "workstations:DVP/4iu54FicWbjvEU44a+Y7izu351Ty7+fbvaiNFas=" ];
    netrc-file = config.sops.secrets.nix-cache-netrc.path;
    narinfo-cache-negative-ttl = 0;
  };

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

  systemd.services.nixos-upgrade = {
    script = lib.mkForce ''
      ${cachePolicy}/bin/nixos-cache-policy upgrade \
        --flake ${lib.escapeShellArg "git+https://forgejo.jetersen.dev/jetersen/dotfiles.git?ref=main"} \
        --host ${lib.escapeShellArg config.networking.hostName} \
        --rebuild ${config.system.build.nixos-rebuild}/bin/nixos-rebuild \
        ${lib.concatMapStringsSep " " (
          name: "--retry-failed-unit ${lib.escapeShellArg "home-manager-${name}.service"}"
        ) (builtins.attrNames config.home-manager.users)}
    '';
    environment.NIX_CONFIG = ''
      always-allow-substitutes = true
      # A missing cached package must fail the upgrade instead of compiling here.
      max-jobs = 0
      builders =
      cores = 4
      fallback = false
    '';
    serviceConfig = {
      StateDirectory = "pc2mqtt";
      StateDirectoryMode = "0700";
      TimeoutStartSec = "6h";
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
      ExecStart = "${cachePolicy}/bin/nixos-cache-policy refresh --netrc ${cacheNetrc}";
      TimeoutStartSec = "16min";
      Nice = 10;
      CPUWeight = 10;
      IOWeight = 10;
    };
  };
  systemd.timers.nixos-cache-retention = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  networking.networkmanager.dispatcherScripts = [
    {
      source = pkgs.writeShellScript "nixos-network-upgrade" ''
        case "$2" in
          up|vpn-up|vpn-down|dhcp4-change|dhcp6-change|connectivity-change)
            ${startUpgrade}
            ;;
        esac
      '';
    }
  ];
  powerManagement.resumeCommands = startUpgrade;
}
