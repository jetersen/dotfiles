# Optional system integration for Steam, including 32-bit graphics and controllers.
{
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
{
  programs.steam = {
    enable = true;
    extraCompatPackages = [ pkgsUnstable.proton-ge-bin ];
    protontricks.enable = true;
  };
  environment.systemPackages = with pkgs; [
    lutris
  ];
  home-manager.users.joseph = {
    xdg.configFile."niri/cfg/gaming-rules.kdl".source = ../assets/config/niri/cfg/gaming-rules.kdl;
    # Keep host-specific rules after the shared gaming defaults.
    dotfiles.niri.extraConfig = lib.mkBefore ''
      include "cfg/gaming-rules.kdl"
    '';
  };
}
