{
  description = "Joseph's NixOS systems";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
    # Keep the upstream nixpkgs pin so the CachyOS kernel matches the binary cache.
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";
    nixpkgs-unstable.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";
    antigravity-cli-source = {
      url = "file+https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.6-5246849309868032/linux-x64/cli_linux_x64.tar.gz";
      flake = false;
    };
    claude-code-source = {
      url = "file+https://downloads.claude.ai/claude-code-releases/2.1.358/linux-x64/claude.zst";
      flake = false;
    };
    aspire = {
      url = "git+https://github.com/microsoft/aspire.git?ref=main&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    codex-cli = {
      url = "file+https://github.com/openai/codex/releases/download/rust-v0.180.0/codex-package-x86_64-unknown-linux-musl.tar.gz";
      flake = false;
    };
    aspire-cli-source = {
      url = "file+https://github.com/microsoft/aspire/releases/download/v17.0.2/aspire-cli-linux-x64-17.0.2.tar.gz";
      flake = false;
    };
    t3code-cli = {
      url = "file+https://github.com/pingdotgg/t3code/releases/download/v0.1.18/t3-0.1.18-linux-x64.tar.gz";
      flake = false;
    };
    t3code-desktop = {
      url = "file+https://github.com/pingdotgg/t3code/releases/download/v0.1.18/T3-Code-x86_64.AppImage";
      flake = false;
    };
    freelens-source = {
      url = "file+https://github.com/freelensapp/freelens/releases/download/v2.2.0/Freelens-2.2.0-linux-amd64.AppImage";
      flake = false;
    };
    tabularis-source = {
      url = "file+https://github.com/TabularisDB/tabularis/releases/download/v0.39.0/tabularis_0.39.0_amd64.AppImage";
      flake = false;
    };
    varlock-source = {
      url = "file+https://github.com/dmno-dev/varlock/releases/download/varlock@1.26.0/varlock-linux-x64.tar.gz";
      flake = false;
    };
    vite-plus-source = {
      url = "file+https://github.com/voidzero-dev/vite-plus/releases/download/v1.12.0/vp-x86_64-unknown-linux-gnu.tar.gz";
      flake = false;
    };
    home-manager = {
      url = "git+https://github.com/nix-community/home-manager.git?ref=release-26.11&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    crane.url = "git+https://github.com/ipetkov/crane.git?rev=4686550ff7a79ed02bde8837276354f25a9a88fd&shallow=1";
    disko = {
      url = "git+https://github.com/nix-community/disko.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "git+https://github.com/Mic92/sops-nix.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware = {
      url = "git+https://github.com/NixOS/nixos-hardware.git?ref=master&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lanzaboote = {
      url = "git+https://github.com/nix-community/lanzaboote.git?ref=refs/tags/v1.2.0&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.crane.follows = "crane";
      inputs.rust-overlay = {
        url = "git+https://github.com/oxalica/rust-overlay.git?rev=1fb104a12a8667045559b2575d6d448ae2fbd99b&shallow=1";
        inputs.nixpkgs.follows = "nixpkgs";
      };
    };
    pulumi-packages = {
      url = "git+https://github.com/unmango/pulumipkgs.git?rev=7d5f173e8437530bcaadca207184849390a95f1a&shallow=1";
      flake = false;
    };
    skill-finder = {
      url = "git+https://github.com/vercel-labs/skills.git?rev=d39719a60cc463f507bec94c362b15b2bdd08a4e&shallow=1";
      flake = false;
    };
    pstack = {
      url = "git+https://github.com/cursor/plugins.git?rev=af458a9b16b38f5777f6961c27cd628910380dfa&shallow=1";
      flake = false;
    };
    tstack = {
      url = "git+https://github.com/t3dotgg/tstack.git?rev=b4260d887cf22bd26617cdf86847138577d46414&shallow=1";
      flake = false;
    };
    lambda-tools-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/amazon.lambda.tools/7.1.2/amazon.lambda.tools.7.1.2.nupkg";
      flake = false;
    };
    dotnet-script-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-script/2.0.1/dotnet-script.2.0.1.nupkg";
      flake = false;
    };
    central-pkg-converter-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/centralisedpackageconverter/1.0.77/centralisedpackageconverter.1.0.77.nupkg";
      flake = false;
    };
    dotnet-counters-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-counters/11.0.756701/dotnet-counters.11.0.756701.nupkg";
      flake = false;
    };
    dotnet-trace-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-trace/11.0.756701/dotnet-trace.11.0.756701.nupkg";
      flake = false;
    };
    dotnet-stack-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-stack/11.0.756701/dotnet-stack.11.0.756701.nupkg";
      flake = false;
    };
    apicompat-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/microsoft.dotnet.apicompat.tool/11.0.101/microsoft.dotnet.apicompat.tool.11.0.101.nupkg";
      flake = false;
    };
    pulumi-schema-tools-source = {
      url = "git+https://github.com/pulumi/schema-tools.git?ref=refs/tags/v0.8.1&shallow=1";
      flake = false;
    };
    pulumi-upgrade-provider-source = {
      url = "git+https://github.com/pulumi/upgrade-provider.git?rev=c416ef5400cae16475dc0f51a8d67dcc1e71d752&shallow=1";
      flake = false;
    };
    powershell-posh-git = {
      url = "git+https://github.com/dahlbyk/posh-git.git?ref=refs/tags/v1.1.0&shallow=1";
      flake = false;
    };
    powershell-cd-extras = {
      url = "git+https://github.com/nickcox/cd-extras.git?ref=refs/tags/v3.0.0&shallow=1";
      flake = false;
    };
    powershell-childitemcolor = {
      url = "git+https://github.com/joonro/Get-ChildItemColor.git?ref=refs/tags/v3.5.2&shallow=1";
      flake = false;
    };
    snitch-source = {
      url = "git+https://github.com/jetersen/snitch.git?ref=integration&shallow=1";
      flake = false;
    };
    dms = {
      url = "git+https://github.com/duxlabs-dev/dux-shell.git?ref=refs/tags/v2.2.2&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-compat = {
        url = "git+https://github.com/NixOS/flake-compat.git?rev=5edf11c44bc78a0d334f6334cdaf7d60d732daab&shallow=1";
        flake = false;
      };
    };
    dank-greeter = {
      url = "git+https://github.com/duxlabs-dev/dux-greeter.git?ref=refs/tags/v2.2.2&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.dux-qt-runtime.follows = "dms/dux-qt-runtime";
    };
    dux-files = {
      url = "git+https://github.com/duxlabs-dev/dux-files.git?ref=refs/tags/v2.2.2&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.dux-qt-runtime.follows = "dms/dux-qt-runtime";
    };
    zen-browser = {
      url = "git+https://github.com/0xc000022070/zen-browser-flake.git?ref=main&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      home-manager,
      disko,
      sops-nix,
      ...
    }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      lanzabooteSystemProfiles = import ./nixos/lib/lanzaboote-system-profiles.nix {
        inherit inputs pkgs;
      };
      pkgsUnstable = import inputs.nixpkgs-unstable {
        inherit (pkgs.stdenv.hostPlatform) system;
        config.allowUnfree = true;
      };
    in
    {
      formatter.x86_64-linux = pkgs.nixfmt-tree;
      checks.x86_64-linux = import ./nixos/tests {
        inherit pkgs inputs;
      };
      packages.x86_64-linux = import ./nixos/packages {
        inherit
          inputs
          pkgs
          pkgsUnstable
          lanzabooteSystemProfiles
          ;
      };
      devShells.x86_64-linux = import ./nixos/dev-shells.nix {
        inherit pkgs;
        dotfilesPackages = inputs.self.packages.x86_64-linux;
      };

      nixosModules = {
        common = { ... }: {
          system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;
          imports = [
            sops-nix.nixosModules.sops
            ./nixos/modules/common.nix
          ];
        };
        desktop =
          {
            pkgs,
            lib,
            ...
          }:
          {
            imports = [
              ./nixos/modules/desktop.nix
              inputs.dank-greeter.nixosModules.default
            ];
            dotfiles.desktop.enable = true;
            environment.systemPackages = [
              inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta
              (pkgs.writeShellScriptBin "zen-browser" ''
                exec ${lib.getExe inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta} "$@"
              '')
            ];
          };
        agent-disk = {
          imports = [
            disko.nixosModules.disko
            ./nixos/modules/agent-disk.nix
          ];
        };
        headless-agent = import ./nixos/modules/headless-agent.nix;
        virtual-spaces = import ./nixos/modules/virtual-spaces.nix;
        encrypted-laptop = {
          imports = [
            disko.nixosModules.disko
            ./nixos/modules/encrypted-laptop.nix
          ];
        };
        secure-boot = {
          imports = [
            lanzabooteSystemProfiles.nixosModules.lanzaboote
            ./nixos/modules/secure-boot.nix
          ];
        };
        workstation =
          { pkgs, ... }:
          {
            imports = [
              inputs.self.nixosModules.common
              home-manager.nixosModules.home-manager
              ./nixos/profiles/workstation.nix
            ];
            programs.command-not-found.enable = false;
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              sharedModules = [ inputs.nix-index-database.homeModules.default ];
              extraSpecialArgs = {
                nixIndexPackages = inputs.nix-index-database.packages.${pkgs.stdenv.hostPlatform.system};
                inherit pkgsUnstable;
                dotfilesPackages = inputs.self.packages.${pkgs.stdenv.hostPlatform.system};
                dmsSource = inputs.dms;
                dmsCommonSource = inputs.dms.inputs.dank-qml-common;
                powershellModules = {
                  posh-git = inputs.powershell-posh-git + "/src";
                  cd-extras = inputs.powershell-cd-extras + "/cd-extras";
                  Get-ChildItemColor = inputs.powershell-childitemcolor + "/src";
                };
                agentSkillSources = {
                  find-skills = inputs.skill-finder + "/skills/find-skills";
                };
              };
            };
          };
        work = import ./nixos/profiles/work.nix;
        gaming = import ./nixos/profiles/gaming.nix;
        framework = import ./nixos/hosts/framework;
        rocket = import ./nixos/hosts/rocket;
      };

      nixosConfigurations = {
        rocket = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs pkgsUnstable; };
          modules = [ inputs.self.nixosModules.rocket ];
        };
        framework = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs pkgsUnstable; };
          modules = [ inputs.self.nixosModules.framework ];
        };
        installer = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [ ./nixos/installer.nix ];
        };
      };
    };
}
