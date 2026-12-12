{ lib, ... }:
let
  schema = builtins.fromJSON (builtins.readFile ../secrets/work-schema.json);
in
{
  sops.secrets = lib.genAttrs schema.userSecrets (_: {
    sopsFile = ../secrets/work.yaml;
    owner = "joseph";
    group = "users";
    mode = "0600";
  });
}
