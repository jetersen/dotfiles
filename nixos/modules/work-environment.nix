{ config, lib, ... }:
let
  private = {
    owner = "joseph";
    group = "users";
    mode = "0600";
  };
  inherit (config.sops) placeholder templates;
  org = placeholder.git-work-org;
  email = placeholder.git-work-email;
  personalEmail = config.home-manager.users.joseph.programs.git.settings.user.email;
  signingKey = lib.trim (builtins.readFile ../keys/joseph.pub);
in
{
  sops.secrets = {
    ai-work-instructions = private // {
      sopsFile = ../secrets/ai-work.yaml;
    };
    varlock-work-schema = private // {
      sopsFile = ../secrets/varlock.yaml;
    };
  }
  // lib.genAttrs [ "git-work-email" "git-work-org" ] (
    _: private // { sopsFile = ../secrets/work-git.yaml; }
  );

  sops.templates = {
    git-work = private // {
      content = ''
        [alias]
          work = config user.email ${email}
      ''
      +
        lib.concatMapStrings
          (
            prefix:
            lib.concatMapStrings
              (name: ''
                [includeIf "hasconfig:remote.*.url:${prefix}${name}/**"]
                  path = "${templates.git-work-identity.path}"
              '')
              [
                org
                "${org}-archives"
              ]
          )
          [
            "git@github.com:"
            "https://github.com/"
          ];
    };
    git-work-identity = private // {
      content = ''
        [user]
          email = ${email}
        [agent]
          work = true
      '';
    };
    git-signers = private // {
      content = ''
        ${personalEmail},${email} namespaces="git" ${signingKey}
      '';
    };
  };
  home-manager.users.joseph.imports = [ ../home/work-environment.nix ];
}
