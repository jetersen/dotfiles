{
  dotfilesPackages,
  lib,
  osConfig,
  pkgs,
  ...
}:
{
  imports = [
    ./remote-sso.nix
  ];

  home.packages =
    with pkgs;
    [
      dotfilesPackages.dotnet-sdk
      dotfilesPackages.pulumi-cli
      dotfilesPackages.pulumi-language-dotnet
      awscli2
      kubectl
      (google-cloud-sdk.withExtraComponents [ google-cloud-sdk.components.gke-gcloud-auth-plugin ])
      nodejs_24 # Includes npm.
      pnpm
      python3
      uv
      powershell
      just
      go
      rustc
      cargo
      rustfmt
      clippy
      stdenv.cc # Linker for Rust and cgo outside project development shells.
      gnumake
      patchelf
      pkg-config
      shellcheck
      sqlite
      xxd
      xvfb-run
      bun
      yq-go
      kargo
      sqlcmd
      actionlint
      git-cliff
      ssm-session-manager-plugin
      kubernetes-helm
      kustomize
      fluxcd
      argocd
      talosctl
      kubectx # Includes kubens.
      btop
      dnsutils
      openssl
      zip
      unzip
      ilspycmd
      dotfilesPackages.aspire-cli
      dotfilesPackages.snitch
      dotfilesPackages.central-pkg-converter
      dotfilesPackages.dotnet-counters
      dotfilesPackages.dotnet-trace
      dotfilesPackages.dotnet-stack
      dotfilesPackages.apicompat
      dotfilesPackages.dotnet-lambda
      dotfilesPackages.dotnet-script
      grpcurl
      dive
      popeye
      duckdb
      glab
      snowflake-cli
      postgresql
      mariadb.client
      crane
      skopeo
      trivy
      (victorialogs.overrideAttrs (old: {
        pname = "vlogscli";
        subPackages = [ "app/vlogscli" ];
        meta = old.meta // {
          mainProgram = "vlogscli";
        };
      }))
      dotfilesPackages.vite-plus
      topf
      (writeShellApplication {
        name = "git-dirty";
        runtimeInputs = [
          bash
          coreutils
          findutils
          git
          gnused
        ];
        text = ''
          exec ${bash}/bin/bash ${../assets/scripts/git-dirty.sh} "$@"
        '';
      })
    ]
    ++ lib.optionals osConfig.dotfiles.desktop.enable [
      dotfilesPackages.tabularis
      charles
      remmina
      dotfilesPackages.freelens
    ];

  home.sessionVariables.DOTNET_ROOT = "${dotfilesPackages.dotnet-sdk}/share/dotnet";

  # Prefer runtimes supplied by Nix or the project's development shell.
  xdg.configFile = {
    "vite-plus/config.json".text = builtins.toJSON {
      nodeShimMode = "system_first";
      packageManagerShimModes = {
        npm = "system_first";
        pnpm = "system_first";
      };
    };
    "kube/homelab-context.yaml".text = ''
      apiVersion: v1
      kind: Config
      current-context: homelab
    '';
  };
}
