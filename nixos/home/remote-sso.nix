{ pkgs, osConfig, ... }:
{
  home.packages =
    map
      (
        tool:
        pkgs.writeShellApplication {
          name = "${tool}-remote-sso";
          runtimeInputs = [
            pkgs.openssh
            osConfig.services.tailscale.package
            pkgs.yq-go
          ];
          text = ''
            exec ${pkgs.python3}/bin/python3 ${../assets/scripts/remote-sso.py} ${tool} "$@"
          '';
        }
      )
      [
        "argocd"
        "kargo"
      ];
}
