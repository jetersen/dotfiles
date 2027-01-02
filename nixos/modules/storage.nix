{ inputs, withSystem, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      _module.args.lanzabooteSystemProfiles = import ../lib/lanzaboote-system-profiles.nix {
        inherit inputs pkgs;
      };
    };

  flake.nixosModules = {
    agent-disk.imports = [
      inputs.disko.nixosModules.disko
      ../system/agent-disk.nix
    ];
    encrypted-laptop.imports = [
      inputs.disko.nixosModules.disko
      ../system/encrypted-laptop.nix
    ];
    secure-boot.imports = [
      (withSystem "x86_64-linux" (args: args.lanzabooteSystemProfiles.nixosModules.lanzaboote))
      ../system/secure-boot.nix
    ];
    workstation.imports = [ ../system/storage-maintenance.nix ];
  };
}
