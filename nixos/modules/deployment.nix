{ lib, ... }:
{
  flake.nixosModules.workstation = {
    imports = [
      ../system/gitops.nix
      ../system/pc2mqtt.nix
    ];
    options.dotfiles.pc2mqtt.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Home Assistant MQTT power control and update notifications.";
    };
  };
}
