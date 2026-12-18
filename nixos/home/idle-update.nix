{ pkgs, dotfilesPackages }:
{
  name,
  Unit,
  Service,
  interval,
  startAtLogin ? true,
}:
let
  inherit (pkgs) lib;
  serviceUnit = Unit // {
    X-SwitchMethod = "keep-old";
  };
  serviceConfig = Service;
  # systemd shows the loaded unit even while its previous invocation is running.
  revision = builtins.hashString "sha256" (builtins.toJSON { inherit serviceUnit serviceConfig; });
  marker = "${pkgs.lib.toUpper name}_NIX_UNIT_REVISION=${revision}";
  updater = pkgs.lib.getExe dotfilesPackages.agent-idle-update;
in
{
  services.${name} = {
    Unit = serviceUnit;
    Service = Service // {
      Environment = (Service.Environment or [ ]) ++ [ marker ];
    };
  }
  // lib.optionalAttrs startAtLogin {
    Install.WantedBy = [ "default.target" ];
  };
  services."${name}-idle-update" = {
    Unit.Description = "Apply staged updates to ${Unit.Description} when idle";
    Service = {
      Type = "oneshot";
      Environment = [ "PATH=${pkgs.systemd}/bin" ];
      ExecStart = "${updater} ${name} ${marker}";
      TimeoutStartSec = 30;
    };
  };
  timers."${name}-idle-update" = {
    Timer = {
      OnBootSec = "1min";
      OnUnitInactiveSec = interval;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
