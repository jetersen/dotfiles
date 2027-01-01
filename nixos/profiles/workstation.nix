# Ordinary desktop/development composition; company access is opt-in.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  dotfilesPackages = inputs.self.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  imports = [
    ../modules/agent-observability.nix
    ../modules/headless-agent.nix
    ../modules/pc2mqtt.nix
    ../modules/t3code-protection.nix
    ../modules/tailscale.nix
    ../modules/virtual-spaces.nix
    ../modules/virtualisation.nix
    ../modules/gitops.nix
    ../modules/storage-maintenance.nix
    ../modules/work-environment.nix
  ];
  options.dotfiles = {
    desktop.enable = lib.mkEnableOption "Wayland desktop environment and GUI applications";
    pc2mqtt.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Home Assistant MQTT power control and update notifications.";
    };
    work.enable = lib.mkEnableOption "company tools and credentials";
  };
  config = {
    home-manager.users.joseph = import ../home/joseph.nix;

    environment.systemPackages = with pkgs; [
      # Build, host and media inspection tools.
      chromium
      ffmpeg-headless
      gnumake
      hyperfine
      imagemagick
      nixd
      nixfmt
      patchelf
      pkg-config
      shellcheck
      stdenv.cc # Linker for Rust and cgo outside project development shells.
      xvfb-run
      dotfilesPackages.glkvm
      dotfilesPackages.workstation-tools
      (writeShellScriptBin "host-hygiene" ''
        exec ${dotfilesPackages.session-tools}/bin/session-tools hygiene "$@"
      '')

      # Runtimes, compilers, LSPs and .NET tooling.
      dotfilesPackages.dotnet-sdk
      (csharp-ls.override {
        dotnetCorePackages = dotnetCorePackages // {
          sdk_10_0 = dotfilesPackages.dotnet-sdk;
        };
      })
      dotfilesPackages.aspire-cli
      dotfilesPackages.snitch
      dotfilesPackages.central-pkg-converter
      dotfilesPackages.dotnet-counters
      dotfilesPackages.dotnet-trace
      dotfilesPackages.dotnet-stack
      ilspycmd
      nodejs_24 # Includes npm.
      typescript
      typescript-language-server
      pnpm
      bun
      (python3.withPackages (
        ps: with ps; [
          boto3
          jsonschema
          pillow
          pyyaml
          requests
        ]
      ))
      pyright
      ruff
      uv
      powershell
      just
      go
      gopls
      rustc
      cargo
      rustfmt
      clippy
      rust-analyzer
      dotfilesPackages.vite-plus
      topf

      # Cloud, Kubernetes, container, Git forge and database CLIs.
      android-tools
      dotfilesPackages.pulumi-cli
      dotfilesPackages.pulumi-language-dotnet
      awscli2
      (google-cloud-sdk.withExtraComponents [ google-cloud-sdk.components.gke-gcloud-auth-plugin ])
      ssm-session-manager-plugin
      chart-testing
      kubectl
      kubeconform
      kubernetes-helm
      kustomize
      fluxcd
      argocd
      kargo
      talosctl
      kubectx # Includes kubens.
      yq-go
      actionlint
      forgejo-cli
      gh
      git-cliff
      grpcurl
      dive
      crane
      skopeo
      trivy
      duckdb
      sqlcmd
      postgresql
      mariadb.client
    ];

    environment.variables.DOTNET_ROOT = "${dotfilesPackages.dotnet-sdk}/share/dotnet";

    # Aspire extracts Linux bundles; T3, Playwright and Unity run downloaded Linux binaries.
    # Keep their loader libraries at nix-ld's stable system path so existing
    # T3 servers can launch newly downloaded browsers without restarting.
    programs.nix-ld = {
      enable = true;
      libraries = with pkgs; [
        icu
        alsa-lib
        at-spi2-core
        cairo
        cups
        dbus
        expat
        fontconfig
        gdk-pixbuf
        glib
        gtk3
        harfbuzz
        libGL
        libdrm
        libgbm
        libx11
        libxcb
        libxcomposite
        libxcursor
        libxdamage
        libxext
        libxfixes
        libxkbcommon
        libxrandr
        mesa
        nspr
        nss
        pango
      ];
    };

    # Monitor application workloads; the compositor and session services live
    # in session.slice and remain outside this pressure-based kill policy.
    systemd.oomd.enable = true;
    systemd.user.slices.app = {
      overrideStrategy = "asDropin";
      sliceConfig = {
        ManagedOOMMemoryPressure = "kill";
        ManagedOOMMemoryPressureLimit = "80%";
      };
    };
  };
}
