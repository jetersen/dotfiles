{
  inputs,
  pkgs,
  pkgsUnstable,
  lanzabooteSystemProfiles,
}:
let
  inherit (pkgs) lib;
  craneLib = inputs.crane.mkLib pkgs;
  rustTool = pkgs.callPackage ./rust-tool.nix { inherit craneLib; };
  deployHosts = builtins.sort builtins.lessThan (
    builtins.filter (name: name != "installer") (builtins.attrNames inputs.self.nixosConfigurations)
  );
  locked = builtins.fromJSON (builtins.readFile ../../flake.lock);
  githubReleaseTag =
    input:
    builtins.head (
      builtins.match ".*/releases/download/([^/]+)/[^/]+" locked.nodes.${input}.locked.url
    );
  nugetTool =
    inputName: pname: nugetName:
    pkgs.callPackage ./nuget-tool.nix {
      inherit pname nugetName;
      source = inputs.${inputName};
      # Keep the URL in flake.nix as the single version pin for Renovate.
      version = builtins.head (
        builtins.match ".*/([^/]+)/[^/]+[.]nupkg" locked.nodes.${inputName}.locked.url
      );
    };
in
lib.fix (self: {
  installer-iso = inputs.self.nixosConfigurations.installer.config.system.build.isoImage;
  dotnet-sdk = pkgs.dotnetCorePackages.combinePackages [
    pkgs.dotnetCorePackages.sdk_11_0-bin
    pkgs.dotnetCorePackages.sdk_10_0-bin
  ];

  lanzaboote-system-profiles = lanzabooteSystemProfiles.packages.lzbt;
  lanzaboote-system-profiles-vm = lanzabooteSystemProfiles.checks.tests.system-profiles;
  lanzaboote-system-profiles-boot-counting-vm =
    lanzabooteSystemProfiles.checks.tests.system-profiles-boot-counting;
  lanzaboote-protected-system-vm = lanzabooteSystemProfiles.checks.tests.protected-system;

  vite-plus = pkgs.callPackage ./vite-plus.nix {
    src = inputs.vite-plus-source;
    version = lib.removePrefix "v" (githubReleaseTag "vite-plus-source");
  };
  microfetch = pkgs.callPackage ./microfetch.nix { inherit rustTool; };
  pstack = pkgs.callPackage ./pstack.nix {
    src = inputs.pstack + "/pstack";
  };
  session-tools = rustTool {
    src = ./session-tools;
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
  worktree-audit = pkgs.callPackage ./worktree-audit.nix {
    workstationTools = self.workstation-tools;
    sessionTools = self.session-tools;
  };
  tstack = pkgs.callPackage ./tstack.nix {
    src = inputs.tstack;
  };
  pc2mqtt = pkgs.callPackage ./pc2mqtt.nix { inherit craneLib; };
  freelens = pkgs.callPackage ./freelens.nix {
    src = inputs.freelens-source;
    version = lib.removePrefix "v" (githubReleaseTag "freelens-source");
  };
  tabularis = pkgs.callPackage ./tabularis.nix {
    src = inputs.tabularis-source;
    version = lib.removePrefix "v" (githubReleaseTag "tabularis-source");
  };

  dotnet-lambda = nugetTool "lambda-tools-source" "dotnet-lambda" "Amazon.Lambda.Tools";
  dotnet-script = nugetTool "dotnet-script-source" "dotnet-script" "dotnet-script";
  central-pkg-converter =
    nugetTool "central-pkg-converter-source" "central-pkg-converter"
      "centralisedpackageconverter";
  dotnet-counters = nugetTool "dotnet-counters-source" "dotnet-counters" "dotnet-counters";
  dotnet-trace = nugetTool "dotnet-trace-source" "dotnet-trace" "dotnet-trace";
  dotnet-stack = nugetTool "dotnet-stack-source" "dotnet-stack" "dotnet-stack";
  apicompat = nugetTool "apicompat-source" "apicompat" "microsoft.dotnet.apicompat.tool";

  snitch = pkgs.callPackage ./snitch.nix {
    dotnet-sdk_10 = pkgs.dotnetCorePackages.sdk_10_0-bin;
    source = inputs.snitch-source;
  };
  varlock = pkgs.callPackage ./varlock.nix {
    src = inputs.varlock-source;
    version = lib.removePrefix "varlock@" (githubReleaseTag "varlock-source");
  };

  claude-code = pkgsUnstable.claude-code.overrideAttrs (previous: {
    version = builtins.head (
      builtins.match ".*/claude-code-releases/([0-9]+\\.[0-9]+\\.[0-9]+)/linux-x64/claude\\.zst" locked.nodes.claude-code-source.locked.url
    );
    src = inputs.claude-code-source;
    passthru = builtins.removeAttrs previous.passthru [ "updateScript" ];
    meta = previous.meta // {
      platforms = [ "x86_64-linux" ];
    };
  });
  antigravity-cli = pkgsUnstable.antigravity-cli.overrideAttrs (previous: {
    version = builtins.head (
      builtins.match ".*/antigravity-cli/([0-9]+\\.[0-9]+\\.[0-9]+)-[^/]+/.*" locked.nodes.antigravity-cli-source.locked.url
    );
    src = inputs.antigravity-cli-source;
    unpackCmd = ''tar -xzf "$curSrc"'';
    installPhase = ''
      runHook preInstall
      install -Dm755 antigravity "$out/libexec/agy"
      install -Dm755 ${./antigravity-wrapper.sh} "$out/bin/agy"
      substituteInPlace "$out/bin/agy" \
        --replace-fail @runtimeShell@ ${pkgs.runtimeShell} \
        --replace-fail @agy@ "$out/libexec/agy" \
        --replace-fail @jq@ ${lib.getExe pkgs.jq} \
        --replace-fail @coreutils@ ${pkgs.coreutils} \
        --replace-fail @storeDir@ ${builtins.storeDir}
      runHook postInstall
    '';
    passthru = builtins.removeAttrs previous.passthru [
      "sources"
      "updateScript"
    ];
    meta = previous.meta // {
      platforms = [ "x86_64-linux" ];
    };
  });
  # Use the complete upstream layout while nixpkgs trails the CLI release.
  codex = pkgs.stdenvNoCC.mkDerivation {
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
    inherit (pkgsUnstable.codex) meta;
  };
  # Upstream's Nix manifest can lag behind its published CLI release.
  aspire-cli = inputs.aspire.packages.x86_64-linux.aspire-cli.overrideAttrs {
    src = inputs.aspire-cli-source;
    # File inputs have no extension. Isolate the archive contents so upstream's
    # recursive install does not copy Nix's build-directory env-vars file.
    unpackCmd = ''mkdir source; tar -xzf "$curSrc" -C source'';
    sourceRoot = "source";
    version = builtins.head (
      builtins.match ".*/v([^/]+)/[^/]+[.]tar[.]gz" locked.nodes.aspire-cli-source.locked.url
    );
  };
  t3code = pkgs.callPackage ./t3code.nix {
    cliArchive = inputs.t3code-cli;
    desktopImage = inputs.t3code-desktop;
    cliUrl = locked.nodes.t3code-cli.locked.url;
    desktopUrl = locked.nodes.t3code-desktop.locked.url;
    inherit (self) codex claude-code antigravity-cli;
  };

  workstation-tools = rustTool {
    src = ./workstation-tools;
    extra = {
      SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      DOTFILES_HOSTS = lib.concatStringsSep "," deployHosts;
    };
    buildInputs = [ pkgs.sqlite ];
    description = "Workstation deployment and T3 completion tools";
  };
  virtual-spaces = pkgs.callPackage ./virtual-spaces.nix { };
  agent-idle-update = rustTool {
    src = ./agent-idle-update;
    buildInputs = [ pkgs.sqlite ];
    description = "Check for idle T3 Code server";
    mainProgram = "agent-idle-update";
  };

  pulumi-cli = pkgs.callPackage ./pulumi-cli.nix { };
  pulumi-language-dotnet =
    pkgs.callPackage "${inputs.pulumi-packages}/pkgs/languages/pulumi-dotnet/package.nix"
      { };
  pulumi-schema-tools = pkgs.callPackage ./pulumi-schema-tools.nix {
    source = inputs.pulumi-schema-tools-source;
    version = lib.removePrefix "refs/tags/v" locked.nodes.pulumi-schema-tools-source.original.ref;
  };
  pulumi-upgrade-provider = pkgs.callPackage ./pulumi-upgrade-provider.nix {
    source = inputs.pulumi-upgrade-provider-source;
  };

  ci-tools =
    let
      mqttHosts = builtins.filter (
        host: inputs.self.nixosConfigurations.${host}.config.dotfiles.pc2mqtt.enable or false
      ) deployHosts;
      ciWorkstationTools = pkgs.symlinkJoin {
        name = "dotfiles-ci-workstation-tools";
        paths = [ self.workstation-tools ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram "$out/bin/workstation-deploy" \
            --set-default DOTFILES_HOSTS ${lib.escapeShellArg (lib.concatStringsSep "," deployHosts)} \
            --set-default DOTFILES_MQTT_HOSTS ${lib.escapeShellArg (lib.concatStringsSep "," mqttHosts)}
        '';
      };
    in
    pkgs.buildEnv {
      name = "dotfiles-ci-tools";
      paths = [
        ciWorkstationTools
        pkgs.attic-client
        pkgsUnstable.nixVersions.latest
        # Keep the evaluation inputs rooted with the exact tools that publish them.
        (pkgs.writeTextDir "share/deployment/evaluation-sources.json" (
          builtins.toJSON [
            (toString self.pc2mqtt.evaluationSource)
            (toString lanzabooteSystemProfiles.evaluationSource)
          ]
        ))
      ];
    };
  # Retain compiled dependencies in the runner store without uploading the
  # transitive Cargo vendor trees with the deployment. Also guard Home Manager
  # closures here rather than in preflight so local git push does not realize
  # newly bumped user packages before CI builds them.
  ci-checks = pkgs.linkFarm "workstation-checks" (
    inputs.self.checks.x86_64-linux
    // {
      closure-guard-home = import ../tests/closure.nix {
        inherit pkgs;
        configurations = inputs.self.nixosConfigurations;
        dotnetSdk = self.dotnet-sdk;
        profile = "home";
      };
      workstation-deps = self.workstation-tools.cargoArtifacts;
      session-deps = self.session-tools.cargoArtifacts;
      agent-idle-update-deps = self.agent-idle-update.cargoArtifacts;
      microfetch-deps = self.microfetch.cargoArtifacts;
    }
  );
  # Force all deployable host derivations, including assertions, without realizing or
  # activating the unpublished systems. The only build here is the test set.
  preflight =
    builtins.deepSeq
      (map (
        host: inputs.self.nixosConfigurations.${host}.config.system.build.toplevel.drvPath
      ) deployHosts)
      (
        pkgs.linkFarm "workstation-preflight" (
          inputs.self.checks.x86_64-linux
          // {
            workstation-deps = self.workstation-tools.cargoArtifacts;
            session-deps = self.session-tools.cargoArtifacts;
            agent-idle-update-deps = self.agent-idle-update.cargoArtifacts;
            microfetch-deps = self.microfetch.cargoArtifacts;
          }
        )
      );
  ci-extras = pkgs.linkFarm "workstation-extras" (
    inputs.self.devShells.x86_64-linux
    // {
      pc2mqtt-deps = self.pc2mqtt.cargoArtifacts;
    }
  );
})
