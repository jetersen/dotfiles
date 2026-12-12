{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  tools = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.session-tools;
  lines = lib.splitString "\n" (builtins.readFile ../assets/config/niri/cfg/input.kdl);
  layout =
    lib.lists.findSingle (m: m != null) (throw "Missing niri layout") (throw "Ambiguous niri layout")
      (map (builtins.match ''[[:space:]]*layout "([a-z,]+)"[[:space:]]*'') lines);
in
{
  services.espanso = {
    enable = true;
    package = pkgs.espanso-wayland;
  };
  systemd.user.services.espanso-layout = {
    description = "Synchronize Espanso with niri's active keyboard layout";
    partOf = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    path = [ pkgs.systemd ];
    serviceConfig = {
      Type = "notify";
      NotifyAccess = "all";
      ExecStart = "${tools}/bin/session-tools layout ${builtins.head layout}";
      Restart = "on-failure";
    };
  };
  systemd.user.services.espanso = {
    requires = [ "espanso-layout.service" ];
    after = [ "espanso-layout.service" ];
    partOf = [ "graphical-session.target" ];
    environment.ESPANSO_CONFIG_DIR = "%t/espanso-niri";
    path = [
      config.programs.niri.package
      pkgs.coreutils
    ];
  };
}
