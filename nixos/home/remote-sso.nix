{ pkgs, osConfig, ... }:
{
  home.packages =
    map
      (
        name:
        pkgs.writeShellApplication {
          inherit name;
          runtimeInputs = [
            pkgs.openssh
            osConfig.services.tailscale.package
            pkgs.yq-go
          ];
          text = ''
            exec ${pkgs.python3}/bin/python3 ${../assets/scripts + "/${name}.py"} "$@"
          '';
        }
      )
      [
        "argocd-remote-sso"
        "kargo-remote-sso"
      ];
}
