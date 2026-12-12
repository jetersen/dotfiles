{ pkgs, osConfig, ... }:
{
  home.packages =
    map
      (
        tool:
        pkgs.writeShellApplication {
          name = "${tool}-remote-sso";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.util-linux
            pkgs.jq
            pkgs.openssh
            osConfig.services.tailscale.package
            pkgs.yq-go
          ];
          text = ''
            set -- ${tool} "$@"
            merge_filter=${../assets/scripts/remote-sso.jq}
          ''
          + builtins.readFile ../assets/scripts/remote-desktop.sh
          + builtins.readFile ../assets/scripts/remote-sso.sh;
        }
      )
      [
        "argocd"
        "kargo"
      ];
}
