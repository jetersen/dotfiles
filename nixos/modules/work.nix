{ lib, ... }:
{
  flake.nixosModules = {
    workstation = {
      imports = [ ../system/work-environment.nix ];
      options.dotfiles.work.enable = lib.mkEnableOption "company tools and credentials";
    };
    work = ../profiles/work.nix;
  };
}
