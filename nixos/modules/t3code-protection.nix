{
  config,
  pkgs,
  ...
}:
let
  uid = toString config.users.users.joseph.uid;
  userMemoryLow = "2G";
  t3MemoryLow = "1536M";
in
{
  # Reclaim protection is bounded by every ancestor of the T3 service.
  systemd.slices = {
    user = {
      overrideStrategy = "asDropin";
      sliceConfig.MemoryLow = userMemoryLow;
    };
    "user-${uid}" = {
      overrideStrategy = "asDropin";
      sliceConfig.MemoryLow = userMemoryLow;
    };
  };
  systemd.user.slices.app.sliceConfig.MemoryLow = t3MemoryLow;

  # A user manager can only lower a child's OOM score to the floor granted by
  # root. Keep ordinary user services killable; only T3 opts into immunity.
  systemd.services."user@${uid}" = {
    overrideStrategy = "asDropin";
    restartIfChanged = false;
    serviceConfig = {
      MemoryLow = userMemoryLow;
      OOMScoreAdjust = -1000;
    };
  };
  systemd.user.settings.Manager.DefaultOOMScoreAdjust = 200;

  # Apply the floor to an existing login without restarting the desktop. Also
  # protect the running server; changing a unit alone does not update its PID.
  system.activationScripts.t3OomProtection = {
    deps = [ "users" ];
    text = ''
      manager_pid=$(${pkgs.systemd}/bin/systemctl show user@${uid}.service --property=MainPID --value 2>/dev/null || true)
      case "$manager_pid" in
        ""|0) ;;
        *[!0-9]*) echo "Invalid user manager PID" >&2; exit 1 ;;
        *)
          if [ -e "/proc/$manager_pid/oom_score_adj" ]; then
            echo -1000 > "/proc/$manager_pid/oom_score_adj"
          fi
          server_pid=$(${pkgs.util-linux}/bin/runuser -u joseph -- \
            ${pkgs.coreutils}/bin/env XDG_RUNTIME_DIR=/run/user/${uid} \
            ${pkgs.systemd}/bin/systemctl --user show t3code.service --property=MainPID --value 2>/dev/null || true)
          case "$server_pid" in
            ""|0) ;;
            *[!0-9]*) echo "Invalid T3 server PID" >&2; exit 1 ;;
            *)
              if [ -e "/proc/$server_pid/oom_score_adj" ]; then
                echo -1000 > "/proc/$server_pid/oom_score_adj"
              fi
              ;;
          esac
          ;;
      esac
    '';
  };

  home-manager.users.joseph.dotfiles.t3code = {
    extraUnit.After = [ "network.target" ];
    extraService = {
      Type = "simple";
      OOMPolicy = "continue";
      MemoryLow = t3MemoryLow;
      OOMScoreAdjust = -1000;
      ManagedOOMPreference = "omit";
      CPUWeight = 1000;
      IOWeight = 1000;
    };
  };
}
