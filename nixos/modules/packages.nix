{ inputs, ... }:
{
  perSystem =
    {
      pkgs,
      system,
      self',
      pkgsUnstable,
      lanzabooteSystemProfiles,
      ...
    }:
    {
      _module.args.pkgsUnstable = import inputs.nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
      };
      formatter = pkgs.nixfmt-tree;
      checks = import ../tests { inherit pkgs inputs; };
      packages = import ../packages {
        inherit
          inputs
          pkgs
          pkgsUnstable
          lanzabooteSystemProfiles
          ;
      };
      devShells = import ../dev-shells.nix {
        inherit pkgs;
        dotfilesPackages = self'.packages;
      };
    };
}
