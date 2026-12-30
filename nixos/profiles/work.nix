{ lib, ... }:
let
  userSecrets =
    sopsFile: names:
    lib.genAttrs names (_: {
      inherit sopsFile;
      owner = "joseph";
      group = "users";
      mode = "0600";
    });
in
{
  dotfiles.work.enable = true;

  sops.secrets =
    userSecrets ../secrets/work.yaml [
      "aws-config"
      "kube-config"
      "npm-config"
      "victorialogs-mcp-url"
    ]
    // userSecrets ../secrets/work-cloud.yaml [
      "work-ecr-registry"
      "work-nuget-config"
    ];

  home-manager.users.joseph.imports = [ ../home/work-cloud.nix ];
}
