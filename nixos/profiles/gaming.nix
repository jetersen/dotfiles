# Optional system integration for Steam, including 32-bit graphics and controllers.
{ pkgs, pkgsUnstable, ... }:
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
    dotfiles.niri.extraConfig = ''
      include "cfg/gaming-rules.kdl"
    '';
  };
}
