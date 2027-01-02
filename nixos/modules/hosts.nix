{
  inputs,
  self,
  withSystem,
  ...
}:
let
  hosts = {
    framework = ../hosts/framework;
    mini = ../hosts/mini;
    rocket = ../hosts/rocket;
  };
  system = "x86_64-linux";
in
{
  flake.nixosModules = hosts;
  flake.nixosConfigurations =
    builtins.mapAttrs (
      name: _:
      inputs.nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit inputs;
          pkgsUnstable = withSystem system (args: args.pkgsUnstable);
        };
        modules = [ self.nixosModules.${name} ];
      }
    ) hosts
    // {
      installer = inputs.nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [ ../installer.nix ];
      };
    };
}
