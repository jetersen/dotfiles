{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.headlessAgent;
  tailscaleBin = "${config.services.tailscale.package}/bin/tailscale";
  netWatchdog = pkgs.writeShellApplication {
    name = "net-watchdog";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.gawk
      pkgs.iproute2
      pkgs.iputils
      pkgs.jq
      pkgs.systemd
    ];
    text = ''
      set -euo pipefail

      gw=$(ip route show default | awk '/default/ { print $3; exit }')
      online=0
      if [[ -n "$gw" ]] && ping -c1 -W3 "$gw" >/dev/null 2>&1; then
        online=1
      elif ping -c1 -W3 1.1.1.1 >/dev/null 2>&1; then
        online=1
      elif curl -fsS --max-time 8 -o /dev/null https://pkgs.tailscale.com; then
        online=1
      fi

      if [[ "$online" -eq 0 ]]; then
        exit 0
      fi

      if ! systemctl is-enabled --quiet tailscaled.service 2>/dev/null; then
        exit 0
      fi

      state=""
      if status_json=$(timeout 10 ${tailscaleBin} status --json --peers=false 2>/dev/null); then
        state=$(printf '%s' "$status_json" | jq -r '.BackendState // ""' 2>/dev/null || true)
      fi

      case "$state" in
        Running|NeedsLogin|NeedsMachineAuth|Stopped)
          ;;
        *)
          echo "net-watchdog: tailscaled backend state is '$state'; restarting tailscaled.service" >&2
          systemctl restart tailscaled.service
          ;;
      esac
    '';
  };
in
{
  options.dotfiles.headlessAgent = {
    enable = lib.mkEnableOption "always-on headless AI agent host reliability settings";
    cpuPerformance = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Set the CPU scaling governor to performance.";
    };
    hardwareWatchdog.enable = lib.mkEnableOption ''
      systemd hardware watchdog (enable after verifying the board's sp5100_tco/iTCO_wdt does not bootloop)
    '';
    netWatchdog.enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      description = "Periodically check network reachability and restart a wedged tailscaled without rebooting.";
    };
    scopedSudo.enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      description = "Allow joseph passwordless sudo for routine operational and diagnostic commands.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      boot.tmp.useTmpfs = lib.mkDefault false;
      powerManagement.cpuFreqGovernor = lib.mkIf cfg.cpuPerformance (lib.mkDefault "performance");

      # Keep an unattended agent box awake and ignore accidental power/lid events.
      systemd.targets = {
        sleep.enable = false;
        suspend.enable = false;
        hibernate.enable = false;
        hybrid-sleep.enable = false;
        suspend-then-hibernate.enable = false;
      };
      services.logind.settings.Login = {
        HandleLidSwitch = "ignore";
        HandleLidSwitchExternalPower = "ignore";
        HandleLidSwitchDocked = "ignore";
        HandleSuspendKey = "ignore";
        HandleHibernateKey = "ignore";
        HandlePowerKey = "ignore";
        IdleAction = "ignore";
      };

      home-manager.users.joseph =
        {
          pkgs,
          lib,
          ...
        }:
        let
          jsonMerge = import ../lib/json-merge.nix { inherit lib pkgs; };
          configureHeadlessT3 = jsonMerge.mkApp {
            name = "configure-headless-t3";
            target = "$HOME/.t3/userdata/settings.json";
            private = true;
            filter = ". + $overlay[0]";
            overlay.keepAwakeWhileAgentsWork = false;
          };
        in
        {
          home.activation.configureHeadlessT3 = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            run ${lib.getExe configureHeadlessT3}
          '';
        };
    })

    (lib.mkIf cfg.hardwareWatchdog.enable {
      systemd.settings.Manager = {
        RuntimeWatchdogSec = "30s";
        RebootWatchdogSec = "2min";
      };
    })

    (lib.mkIf cfg.netWatchdog.enable {
      systemd.services.net-watchdog = {
        description = "Recover wedged tailscaled on an always-on agent host";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe netWatchdog;
        };
      };
      systemd.timers.net-watchdog = {
        description = "Periodic network and Tailscale watchdog";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5min";
          OnUnitActiveSec = "2min";
        };
      };
    })

    (lib.mkIf cfg.scopedSudo.enable {
      security.sudo.extraRules = [
        {
          users = [ "joseph" ];
          commands = [
            {
              command = "/run/current-system/sw/bin/systemctl start nixos-upgrade.service";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/systemctl status nixos-upgrade.service";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/systemctl restart tailscaled.service";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/resolvectl";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/journalctl";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
    })
  ];
}
