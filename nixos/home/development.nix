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
