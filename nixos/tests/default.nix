{
  pkgs,
  inputs,
}:
let
  configurations = inputs.self.nixosConfigurations;
  deployHosts = builtins.sort builtins.lessThan (
    builtins.filter (name: name != "installer") (builtins.attrNames configurations)
  );
  desktopHosts = builtins.filter (
    name: configurations.${name}.config.dotfiles.desktop.enable or false
  ) deployHosts;
  sharedUiDependency =
    name: source:
    let
      releaseLock = builtins.fromJSON (builtins.readFile "${source}/flake.lock");
    in
    assert pkgs.lib.assertMsg (
      source.inputs.dank-qml-common.rev == releaseLock.nodes.dank-qml-common.locked.rev
    ) "${name} must use the shared UI revision tested by its release";
    pkgs.runCommand "${name}-ui-dependency" { } ''
      test -f ${source.inputs.dank-qml-common}/DCommon/Common/FontSource.qml
      touch "$out"
    '';
in
{
  immutable-file-inputs =
    let
      lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
      isImmutableFileUrl =
        url:
        builtins.any (pattern: builtins.match pattern url != null) [
          "https://github\\.com/[^/]+/[^/]+/releases/download/[^/]+/.*"
          "https://api\\.nuget\\.org/v3-flatcontainer/[^/]+/[0-9]+\\.[0-9]+\\.[0-9]+/.*"
          "https://storage\\.googleapis\\.com/antigravity-public/antigravity-cli/[0-9]+\\.[0-9]+\\.[0-9]+-[0-9]+/.*"
          "https://downloads\\.claude\\.ai/claude-code-releases/[0-9]+\\.[0-9]+\\.[0-9]+/linux-x64/claude\\.zst"
        ];
      mutable = pkgs.lib.filterAttrs (
        _: node: (node.locked.type or null) == "file" && !isImmutableFileUrl (node.locked.url or "")
      ) lock.nodes;
      bad = pkgs.lib.mapAttrsToList (name: node: "${name}: ${node.locked.url or ""}") mutable;
    in
    assert pkgs.lib.assertMsg (bad == [ ]) (
      "Mutable file flake inputs break evaluation whenever upstream changes in place:\n"
      + pkgs.lib.concatStringsSep "\n" bad
    );
    pkgs.runCommand "immutable-file-inputs" { } "touch $out";
  repo-lint =
    let
      src = pkgs.lib.fileset.toSource {
        root = ../..;
        fileset = pkgs.lib.fileset.unions [
          ../../flake.nix
          ../../statix.toml
          ../../nixos
        ];
      };
    in
    pkgs.runCommand "repo-lint"
      {
        nativeBuildInputs = with pkgs; [
          deadnix
          fish
          nixfmt
          shellcheck
          statix
        ];
      }
      ''
        export HOME="$TMPDIR"
        cd ${src}
        deadnix --fail --exclude nixos/hosts/framework/hardware-configuration.nix nixos/hosts/mini/hardware-configuration.nix nixos/hosts/rocket/hardware-configuration.nix -- .
        statix check .
        mapfile -t nix_files < <(find . -name '*.nix' ! -name 'hardware-configuration.nix' | sort)
        nixfmt --check "''${nix_files[@]}"
        mapfile -t shell_files < <(find . \( -name '*.sh' -o -name '*.bash' \) | sort)
        shellcheck "''${shell_files[@]}"
        while IFS= read -r fish_file; do
          fish -n "$fish_file"
        done < <(find . -name '*.fish' | sort)
        touch "$out"
      '';
  sync-homelab =
    pkgs.runCommand "sync-homelab"
      {
        nativeBuildInputs = [
          pkgs.gitMinimal
          pkgs.shellcheck
        ];
      }
      ''
        export HOME="$TMPDIR"
        mkdir scripts tests
        cp ${../../scripts/sync-homelab} scripts/sync-homelab
        cp ${../../tests/sync-homelab.sh} tests/sync-homelab.sh
        shellcheck scripts/sync-homelab tests/sync-homelab.sh
        chmod +w scripts/sync-homelab
        patchShebangs scripts
        bash tests/sync-homelab.sh
        touch "$out"
      '';
  dms-ui-dependency = sharedUiDependency "dms" inputs.dms;
  greeter-ui-dependency = sharedUiDependency "greeter" inputs.dank-greeter;
  files-ui-dependency = sharedUiDependency "files" inputs.dux-files;
  quickshell-api = pkgs.runCommand "quickshell-api" { } ''
    mkdir -m 700 "$TMPDIR/runtime"
    export XDG_RUNTIME_DIR="$TMPDIR/runtime"
    export QT_QPA_PLATFORM=offscreen
    quickshell=${
      pkgs.lib.getExe
        configurations.${builtins.head desktopHosts}.config.programs.dux-shell.quickshell.package
    }
    # Exercise the executable DMS finds on PATH, including package collisions.
    for profile in ${
      pkgs.lib.concatMapStringsSep " " (host: "${configurations.${host}.config.system.path}") desktopHosts
    }; do
      test "$(readlink -f "$profile/bin/quickshell")" = "$(readlink -f "$quickshell")"
    done
    trap '"$quickshell" kill -p ${./quickshell-api.qml} >/dev/null 2>&1 || true' EXIT
    ${pkgs.coreutils}/bin/timeout 15 \
      "$quickshell" -d -p ${./quickshell-api.qml}
    touch "$out"
  '';
  boot-profile = import ./boot-profile.nix { inherit pkgs configurations; };
  t3-browser-libraries = import ./browser.nix { inherit pkgs configurations; };
  closure-guard-system = import ./closure.nix {
    inherit pkgs configurations;
    dotnetSdk = inputs.self.packages.x86_64-linux.dotnet-sdk;
    profile = "system";
  };
  activation-scripts = import ./activation.nix { inherit pkgs configurations; };
  desktop-activation = import ./desktop.nix { inherit pkgs inputs configurations; };
  wayland-clipboard = import ./clipboard.nix { inherit pkgs; };
  tooling-unit = import ./tooling.nix {
    inherit pkgs;
    packages = inputs.self.packages.x86_64-linux;
  };
  dotnet-sdk = import ./dotnet.nix { inherit pkgs inputs configurations; };
  native-session-tools = inputs.self.packages.x86_64-linux.session-tools;
  glkvm = inputs.self.packages.x86_64-linux.glkvm;
  virtual-spaces = inputs.self.packages.x86_64-linux.virtual-spaces;
  module-contracts = import ./modules.nix {
    inherit pkgs inputs configurations;
  };
  notifier = import ./notifier.nix {
    inherit pkgs;
    tools = inputs.self.packages.x86_64-linux.workstation-tools;
  };
  deployment = import ./deployment.nix {
    inherit pkgs;
    tools = inputs.self.packages.x86_64-linux.workstation-tools;
  };
  # These exact packages already run their native suites during system builds.
  # Referencing them here also makes a standalone flake check execute the tests,
  # with Nix sharing/substituting the same outputs rather than running them twice.
  native-lanzaboote = configurations.framework.config.boot.lanzaboote.package;
  native-agent-idle-update = inputs.self.packages.x86_64-linux.agent-idle-update;
  native-microfetch = inputs.self.packages.x86_64-linux.microfetch;
  native-pc2mqtt = inputs.self.packages.x86_64-linux.pc2mqtt;
}
