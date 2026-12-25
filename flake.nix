{
  description = "Joseph's NixOS systems";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
    # Keep the upstream nixpkgs pin so the CachyOS kernel matches the binary cache.
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";
    nixpkgs-master.url = "github:NixOS/nixpkgs/master";
    nixpkgs-unstable.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";
    antigravity-cli-manifest = {
      url = "file+https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json";
      flake = false;
    };
    aspire = {
      url = "git+https://github.com/microsoft/aspire.git?ref=main&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    music-assistant-desktop = {
      url = "file+https://github.com/music-assistant/desktop-app/releases/download/0.8.3/Music.Assistant_0.8.3_amd64.deb";
      flake = false;
    };
    codex-cli = {
      url = "file+https://github.com/openai/codex/releases/download/rust-v0.180.0/codex-package-x86_64-unknown-linux-musl.tar.gz";
      flake = false;
    };
    aspire-cli-source = {
      url = "file+https://github.com/microsoft/aspire/releases/download/v13.6.2/aspire-cli-linux-x64-13.6.2.tar.gz";
      flake = false;
    };
    t3code-cli = {
      url = "file+https://github.com/pingdotgg/t3code/releases/download/v0.1.17/t3-0.1.17-linux-x64.tar.gz";
      flake = false;
    };
    t3code-desktop = {
      url = "file+https://github.com/pingdotgg/t3code/releases/download/v0.1.17/T3-Code-x86_64.AppImage";
      flake = false;
    };
    freelens-source = {
      url = "file+https://github.com/freelensapp/freelens/releases/download/v2.2.0/Freelens-2.2.0-linux-amd64.AppImage";
      flake = false;
    };
    proton-ge-source = {
      url = "file+https://github.com/GloriousEggroll/proton-ge-custom/releases/download/GE-Proton11-19/GE-Proton11-19-x86_64.tar.gz";
      flake = false;
    };
    topf-source = {
      url = "file+https://github.com/postfinance/topf/releases/download/v0.7.0/topf_linux_amd64.tar.gz";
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
    agentsview-source = {
      url = "file+https://github.com/kenn-io/agentsview/releases/download/v0.47.0/agentsview_0.47.0_linux_amd64.tar.gz";
      flake = false;
    };
    kennembed-source = {
      url = "file+https://github.com/kenn-io/kit/releases/download/v0.48.2-face.6/kennembed_0.48.2-face.6_linux_amd64.tar.gz";
      flake = false;
    };
    nomic-model-source = {
      url = "file+https://huggingface.co/nomic-ai/nomic-embed-text-v1.5/resolve/e9b6763023c676ca8431644204f50c2b100d9aab/onnx/model_fp16.onnx";
      flake = false;
    };
    nomic-tokenizer-source = {
      url = "file+https://huggingface.co/nomic-ai/nomic-embed-text-v1.5/resolve/e9b6763023c676ca8431644204f50c2b100d9aab/tokenizer.json";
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
    crane.url = "git+https://github.com/ipetkov/crane.git?rev=d34be037e76a38deabf3b0e5605781e667f806f0&shallow=1";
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
      url = "git+https://github.com/unmango/pulumipkgs.git?rev=dbd197806425e216da63a69ce43569e3c92ddeff&shallow=1";
      flake = false;
    };
    dms-storage-monitor = {
      url = "git+https://github.com/jetersen/dms-storage-monitor.git?rev=1732a2de807e64e98480d46b75ae76d9bb34b092&shallow=1";
      flake = false;
    };
    skill-finder = {
      url = "git+https://github.com/vercel-labs/skills.git?rev=cf40f6eb937e8ec9212250622e95d59b276f6802&shallow=1";
      flake = false;
    };
    pstack = {
      url = "git+https://github.com/cursor/plugins.git?rev=3f7f415a493a0d5d42c8a178469f0146e8e7f6a1&shallow=1";
      flake = false;
    };
    tstack = {
      url = "git+https://github.com/t3dotgg/tstack.git?rev=b4260d887cf22bd26617cdf86847138577d46414&shallow=1";
      flake = false;
    };
    lambda-tools-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/amazon.lambda.tools/7.1.1/amazon.lambda.tools.7.1.1.nupkg";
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
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-counters/10.0.750501/dotnet-counters.10.0.750501.nupkg";
      flake = false;
    };
    dotnet-trace-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-trace/10.0.750501/dotnet-trace.10.0.750501.nupkg";
      flake = false;
    };
    dotnet-stack-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/dotnet-stack/11.0.756701/dotnet-stack.11.0.756701.nupkg";
      flake = false;
    };
    apicompat-source = {
      url = "file+https://api.nuget.org/v3-flatcontainer/microsoft.dotnet.apicompat.tool/10.0.405/microsoft.dotnet.apicompat.tool.10.0.405.nupkg";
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
      url = "git+https://github.com/duxlabs-dev/dux-shell.git?ref=refs/tags/v2.2.1&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-compat = {
        url = "git+https://github.com/NixOS/flake-compat.git?rev=5edf11c44bc78a0d334f6334cdaf7d60d732daab&shallow=1";
        flake = false;
      };
    };
    dank-greeter = {
      url = "git+https://github.com/duxlabs-dev/dux-greeter.git?ref=refs/tags/v2.2.1&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dux-files = {
      url = "git+https://github.com/duxlabs-dev/dux-files.git?ref=refs/tags/v2.2.1&shallow=1";
      inputs.nixpkgs.follows = "nixpkgs";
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
      rustTool = pkgs.callPackage ./nixos/packages/rust-tool.nix {
        craneLib = inputs.crane.mkLib pkgs;
      };
      lanzabooteSystemProfiles = import ./nixos/lib/lanzaboote-system-profiles.nix {
        inherit inputs pkgs;
      };
      pkgsMaster = import inputs.nixpkgs-master {
        inherit (pkgs.stdenv.hostPlatform) system;
        config.allowUnfree = true;
      };
      agentSearchPackages = pkgs.callPackage ./nixos/packages/agent-session-search.nix {
        agentsviewArchive = inputs.agentsview-source;
        agentsviewVersion = pkgs.lib.removePrefix "v" (githubReleaseTag "agentsview-source");
        kennembedArchive = inputs.kennembed-source;
        kennembedVersion = pkgs.lib.removePrefix "v" (githubReleaseTag "kennembed-source");
        modelFile = inputs.nomic-model-source;
        tokenizerFile = inputs.nomic-tokenizer-source;
        modelRevision = builtins.head (
          builtins.match ".*/resolve/([^/]+)/.*" locked.nodes.nomic-model-source.locked.url
        );
      };
      locked = builtins.fromJSON (builtins.readFile ./flake.lock);
      githubReleaseTag =
        input:
        builtins.head (
          builtins.match ".*/releases/download/([^/]+)/[^/]+" locked.nodes.${input}.locked.url
        );
      nugetTool =
        inputName: pname: nugetName:
        pkgs.callPackage ./nixos/packages/nuget-tool.nix {
          inherit pname nugetName;
          source = inputs.${inputName};
          # Keep the URL in flake.nix as the single version pin for Renovate.
          version = builtins.head (
            builtins.match ".*/([^/]+)/[^/]+[.]nupkg" locked.nodes.${inputName}.locked.url
          );
        };
    in
    {
      formatter.x86_64-linux = pkgs.nixfmt;
      checks.x86_64-linux = import ./nixos/tests {
        inherit pkgs inputs;
      };
      packages.x86_64-linux.installer-iso =
        inputs.self.nixosConfigurations.installer.config.system.build.isoImage;
      packages.x86_64-linux.nixos-anywhere = pkgs.nixos-anywhere;
      # Generated with nixpkgs' generate-dotnet-sdk --sdk -o
      # nixos/packages/dotnet-11-releases.nix 11.0.100.
      packages.x86_64-linux.dotnet-sdk_11 =
        (pkgs.dotnetCorePackages.buildDotnetSdk ./nixos/packages/dotnet-11-releases.nix).sdk;
      packages.x86_64-linux.dotnet-sdk = pkgs.dotnetCorePackages.combinePackages [
        inputs.self.packages.x86_64-linux.dotnet-sdk_11
        pkgs.dotnet-sdk_10
      ];
      packages.x86_64-linux.lanzaboote-system-profiles = lanzabooteSystemProfiles.packages.lzbt;
      packages.x86_64-linux.lanzaboote-system-profiles-vm =
        lanzabooteSystemProfiles.checks.tests.system-profiles;
      packages.x86_64-linux.lanzaboote-system-profiles-boot-counting-vm =
        lanzabooteSystemProfiles.checks.tests.system-profiles-boot-counting;
      packages.x86_64-linux.lanzaboote-protected-system-vm =
        lanzabooteSystemProfiles.checks.tests.protected-system;
      packages.x86_64-linux.ssh-to-age = pkgs.ssh-to-age;
      packages.x86_64-linux.vite-plus = pkgs.callPackage ./nixos/packages/vite-plus.nix {
        src = inputs.vite-plus-source;
        version = pkgs.lib.removePrefix "v" (githubReleaseTag "vite-plus-source");
      };
      packages.x86_64-linux.proton-ge = pkgs.callPackage ./nixos/packages/proton-ge.nix {
        src = inputs.proton-ge-source;
        version = githubReleaseTag "proton-ge-source";
      };
      packages.x86_64-linux.microfetch = pkgs.callPackage ./nixos/packages/microfetch.nix { };
      packages.x86_64-linux.pstack = pkgs.callPackage ./nixos/packages/pstack.nix {
        src = inputs.pstack + "/pstack";
      };
      packages.x86_64-linux.session-tools = rustTool {
        src = ./nixos/packages/session-tools;
        buildInputs = [
          pkgs.sqlite
          pkgs.dbus
        ];
        checkInputs = [
          pkgs.dbus
          pkgs.gnome-keyring
        ];
        description = "Desktop and agent session helpers";
        extra.TEST_KEYRING = "1";
      };
      packages.x86_64-linux.worktree-audit = pkgs.callPackage ./nixos/packages/worktree-audit.nix {
        workstationTools = inputs.self.packages.x86_64-linux.workstation-tools;
        sessionTools = inputs.self.packages.x86_64-linux.session-tools;
      };
      packages.x86_64-linux.tstack = pkgs.callPackage ./nixos/packages/tstack.nix {
        src = inputs.tstack;
      };
      packages.x86_64-linux.music-assistant-desktop =
        pkgs.callPackage ./nixos/packages/music-assistant-desktop.nix
          {
            src = inputs.music-assistant-desktop;
            version = builtins.head (
              builtins.match ".*/download/([^/]+)/[^/]+[.]deb" locked.nodes.music-assistant-desktop.locked.url
            );
          };
      packages.x86_64-linux.pc2mqtt = pkgs.callPackage ./nixos/packages/pc2mqtt.nix {
        craneLib = inputs.crane.mkLib pkgs;
      };
      packages.x86_64-linux.agentsview = agentSearchPackages.agentsview;
      packages.x86_64-linux.kennembed = agentSearchPackages.kennembed;
      packages.x86_64-linux.nomic-embed-text = agentSearchPackages.nomic-embed-text;
      packages.x86_64-linux.topf = pkgs.callPackage ./nixos/packages/topf.nix {
        src = inputs.topf-source;
        version = pkgs.lib.removePrefix "v" (githubReleaseTag "topf-source");
      };
      packages.x86_64-linux.unlock-keyring = pkgs.callPackage ./nixos/packages/unlock-keyring.nix {
        sessionTools = inputs.self.packages.x86_64-linux.session-tools;
      };
      packages.x86_64-linux.freelens = pkgs.callPackage ./nixos/packages/freelens.nix {
        src = inputs.freelens-source;
        version = pkgs.lib.removePrefix "v" (githubReleaseTag "freelens-source");
      };
      packages.x86_64-linux.dotnet-lambda =
        nugetTool "lambda-tools-source" "dotnet-lambda"
          "Amazon.Lambda.Tools";
      packages.x86_64-linux.dotnet-script =
        nugetTool "dotnet-script-source" "dotnet-script"
          "dotnet-script";
      packages.x86_64-linux.central-pkg-converter =
        nugetTool "central-pkg-converter-source" "central-pkg-converter"
          "centralisedpackageconverter";
      packages.x86_64-linux.dotnet-counters =
        nugetTool "dotnet-counters-source" "dotnet-counters"
          "dotnet-counters";
      packages.x86_64-linux.dotnet-trace = nugetTool "dotnet-trace-source" "dotnet-trace" "dotnet-trace";
      packages.x86_64-linux.dotnet-stack = nugetTool "dotnet-stack-source" "dotnet-stack" "dotnet-stack";
      packages.x86_64-linux.apicompat =
        nugetTool "apicompat-source" "apicompat"
          "microsoft.dotnet.apicompat.tool";
      packages.x86_64-linux.snitch = pkgs.callPackage ./nixos/packages/snitch.nix {
        source = inputs.snitch-source;
      };
      packages.x86_64-linux.varlock = pkgs.callPackage ./nixos/packages/varlock.nix {
        src = inputs.varlock-source;
        version = pkgs.lib.removePrefix "varlock@" (githubReleaseTag "varlock-source");
      };
      packages.x86_64-linux.claude-code = pkgsMaster.claude-code;
      packages.x86_64-linux.antigravity-cli = pkgsMaster.antigravity-cli.overrideAttrs (previous: {
        passthru = builtins.removeAttrs previous.passthru [ "updateScript" ] // {
          sources =
            let
              manifest = builtins.fromJSON (builtins.readFile inputs.antigravity-cli-manifest.outPath);
            in
            {
              inherit (manifest) version;
              platforms.x86_64-linux.glibc = {
                inherit (manifest) url;
                hash = builtins.convertHash {
                  hash = manifest.sha512;
                  hashAlgo = "sha512";
                  toHashFormat = "sri";
                };
              };
            };
        };
      });
      # Use the complete upstream layout while nixpkgs trails the CLI release.
      packages.x86_64-linux.codex = pkgs.stdenvNoCC.mkDerivation {
        pname = "codex";
        version = builtins.head (
          builtins.match ".*/rust-v([^/]+)/[^/]+[.]tar[.]gz" locked.nodes.codex-cli.locked.url
        );
        src = inputs.codex-cli;
        nativeBuildInputs = [ pkgs.installShellFiles ];
        unpackPhase = ''
          tar -xzf "$src"
        '';
        installPhase = ''
          runHook preInstall
          mkdir -p "$out"
          cp -a bin codex-package.json codex-path codex-resources "$out/"
          installShellCompletion --cmd codex \
            --bash <("$out/bin/codex" completion bash) \
            --fish <("$out/bin/codex" completion fish) \
            --zsh <("$out/bin/codex" completion zsh)
          runHook postInstall
        '';
        # Preserve the packaged executables for the app-server's identity checks.
        dontFixup = true;
        doInstallCheck = true;
        nativeInstallCheckInputs = [ pkgs.versionCheckHook ];
        meta = pkgsMaster.codex.meta;
      };
      # Upstream's Nix manifest can lag behind its published CLI release.
      packages.x86_64-linux.aspire-cli = inputs.aspire.packages.x86_64-linux.aspire-cli.overrideAttrs {
        src = inputs.aspire-cli-source;
        # File inputs have no extension. Isolate the archive contents so upstream's
        # recursive install does not copy Nix's build-directory env-vars file.
        unpackCmd = ''mkdir source; tar -xzf "$curSrc" -C source'';
        sourceRoot = "source";
        version = builtins.head (
          builtins.match ".*/v([^/]+)/[^/]+[.]tar[.]gz" locked.nodes.aspire-cli-source.locked.url
        );
      };
      packages.x86_64-linux.t3code = pkgs.callPackage ./nixos/packages/t3code.nix {
        cliArchive = inputs.t3code-cli;
        desktopImage = inputs.t3code-desktop;
        cliUrl = locked.nodes.t3code-cli.locked.url;
        desktopUrl = locked.nodes.t3code-desktop.locked.url;
        codex = inputs.self.packages.x86_64-linux.codex;
        claude-code = inputs.self.packages.x86_64-linux.claude-code;
        antigravity-cli = inputs.self.packages.x86_64-linux.antigravity-cli;
      };
      packages.x86_64-linux.workstation-tools = rustTool {
        src = ./nixos/packages/workstation-tools;
        extra.SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
        buildInputs = [ pkgs.sqlite ];
        description = "Workstation deployment and T3 completion tools";
      };
      packages.x86_64-linux.agent-idle-update =
        pkgs.callPackage ./nixos/packages/agent-idle-update.nix
          { };
      packages.x86_64-linux.pulumi-schema-tools =
        pkgs.callPackage ./nixos/packages/pulumi-schema-tools.nix
          {
            source = inputs.pulumi-schema-tools-source;
            version = nixpkgs.lib.removePrefix "refs/tags/v" locked.nodes.pulumi-schema-tools-source.original.ref;
          };
      packages.x86_64-linux.pulumi-upgrade-provider =
        pkgs.callPackage ./nixos/packages/pulumi-upgrade-provider.nix
          {
            source = inputs.pulumi-upgrade-provider-source;
          };
      devShells.x86_64-linux = import ./nixos/dev-shells.nix {
        inherit pkgs;
        dotfilesPackages = inputs.self.packages.x86_64-linux;
      };
      packages.x86_64-linux.ci-tools = pkgs.buildEnv {
        name = "dotfiles-ci-tools";
        paths = [
          inputs.self.packages.x86_64-linux.workstation-tools
          pkgs.attic-client
          pkgsMaster.nixVersions.latest
          # Keep the evaluation inputs rooted with the exact tools that publish them.
          (pkgs.writeTextDir "share/deployment/evaluation-sources.json" (
            builtins.toJSON [
              (toString inputs.self.packages.x86_64-linux.pc2mqtt.evaluationSource)
              (toString lanzabooteSystemProfiles.evaluationSource)
            ]
          ))
        ];
      };
      # Retain compiled dependencies in the runner store without uploading the
      # transitive Cargo vendor trees with the deployment.
      packages.x86_64-linux.ci-checks = pkgs.linkFarm "workstation-checks" (
        inputs.self.checks.x86_64-linux
        // {
          workstation-deps = inputs.self.packages.x86_64-linux.workstation-tools.cargoArtifacts;
          session-deps = inputs.self.packages.x86_64-linux.session-tools.cargoArtifacts;
        }
      );
      # Force both full derivations, including assertions, without realizing or
      # activating the unpublished systems. The only build here is the test set.
      packages.x86_64-linux.preflight = builtins.deepSeq (map
        (host: inputs.self.nixosConfigurations.${host}.config.system.build.toplevel.drvPath)
        [
          "framework"
          "rocket"
        ]
      ) inputs.self.packages.x86_64-linux.ci-checks;
      packages.x86_64-linux.ci-extras =
        let
          packages = inputs.self.packages.x86_64-linux;
        in
        pkgs.linkFarm "workstation-extras" (
          inputs.self.devShells.x86_64-linux
          // {
            proton = packages.proton-ge.out;
            proton-compat = packages.proton-ge.steamcompattool;
            pc2mqtt-deps = packages.pc2mqtt.cargoArtifacts;
          }
        );
      packages.x86_64-linux.pulumi-cli = pkgs.callPackage ./nixos/packages/pulumi-cli.nix { };
      packages.x86_64-linux.pulumi-language-dotnet =
        pkgs.callPackage "${inputs.pulumi-packages}/pkgs/languages/pulumi-dotnet/package.nix"
          { };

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
            programs.dux-shell.package =
              lib.mkDefault
                inputs.dms.packages.${pkgs.stdenv.hostPlatform.system}.default;
            environment.systemPackages = [
              inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta
              (pkgs.writeShellScriptBin "zen-browser" ''
                exec ${lib.getExe inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta} "$@"
              '')
            ];
          };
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
              inputs.self.nixosModules.desktop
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
                inherit pkgsMaster;
                pkgsUnstable = import inputs.nixpkgs-unstable {
                  inherit (pkgs.stdenv.hostPlatform) system;
                  config.allowUnfree = true;
                };
                dotfilesPackages = inputs.self.packages.${pkgs.stdenv.hostPlatform.system};
                dmsSource = inputs.dms;
                dmsCommonSource = inputs.dms.inputs.dank-qml-common;
                storageMonitorSource = inputs.dms-storage-monitor;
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
        work = {
          imports = [
            ./nixos/profiles/work.nix
          ];
        };
        gaming = import ./nixos/profiles/gaming.nix;
        framework = import ./nixos/hosts/framework;
        rocket = import ./nixos/hosts/rocket;
      };

      nixosConfigurations = {
        rocket = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs; };
          modules = [ inputs.self.nixosModules.rocket ];
        };
        framework = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs; };
          modules = [ inputs.self.nixosModules.framework ];
        };
        installer = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [ ./nixos/installer.nix ];
        };
      };
    };
}
