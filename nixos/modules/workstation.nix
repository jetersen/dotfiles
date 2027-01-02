{ inputs, self, ... }:
{
  flake.nixosModules = {
    common = {
      system.configurationRevision = self.rev or self.dirtyRev or null;
      imports = [
        inputs.sops-nix.nixosModules.sops
        ../system/common.nix
      ];
    };

    workstation =
      { pkgs, pkgsUnstable, ... }:
      {
        imports = [
          self.nixosModules.common
          inputs.home-manager.nixosModules.home-manager
          ../profiles/workstation.nix
          ../system/tailscale.nix
          ../system/virtualisation.nix
        ];
        programs.command-not-found.enable = false;
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          sharedModules = [ inputs.nix-index-database.homeModules.default ];
          extraSpecialArgs = {
            nixIndexPackages = inputs.nix-index-database.packages.${pkgs.stdenv.hostPlatform.system};
            inherit pkgsUnstable;
            dotfilesPackages = self.packages.${pkgs.stdenv.hostPlatform.system};
            powershellModules = {
              posh-git = inputs.powershell-posh-git + "/src";
              cd-extras = inputs.powershell-cd-extras + "/cd-extras";
              Get-ChildItemColor = inputs.powershell-childitemcolor + "/src";
            };
          };
          users.joseph.imports = [
            ../home/joseph.nix
            ../home/development.nix
            ../home/direnv.nix
            ../home/git.nix
            ../home/nix-index.nix
            ../home/shell.nix
            ../home/ssh.nix
            ../home/prompt.nix
          ];
        };
      };
  };
}
