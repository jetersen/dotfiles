{
  agentSkillSources,
  config,
  dotfilesPackages,
  lib,
  osConfig,
  pkgs,
  pkgsUnstable,
  ...
}:
let
  workEnabled = osConfig.dotfiles.work.enable;
  mcpPolicy = {
    remove = [
      "rea"
      "codegraph"
    ]
    ++ lib.optional (!workEnabled) "victorialogs";
    servers = lib.optionalAttrs workEnabled {
      victorialogs = {
        type = "http";
        urlFile = osConfig.sops.secrets.victorialogs-mcp-url.path;
      };
    };
  };
  configureAiMcp = pkgs.writeShellApplication {
    name = "configure-ai-mcp";
    text = ''
      exec ${dotfilesPackages.session-tools}/bin/session-tools mcp ${lib.escapeShellArg (builtins.toJSON mcpPolicy)}
    '';
  };
  t3FontFamily = "Inter Variable, Noto Color Emoji";
  t3Typography = {
    fontFamilyComposer = t3FontFamily;
    fontFamilySans = t3FontFamily;
  };
  configureT3Typography = pkgs.writeShellApplication {
    name = "configure-t3-typography";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      umask 077
      directory="$HOME/.t3/userdata"
      mkdir -p "$directory"
      settings="$directory/client-settings.json"
      input=/dev/stdin
      if [[ -s "$settings" ]]; then input="$settings"; fi
      temporary=$(mktemp "$directory/.typography.XXXXXX")
      trap 'rm -f "$temporary"' EXIT
      jq --argjson typography ${lib.escapeShellArg (builtins.toJSON t3Typography)} \
        '. + $typography' "$input" <<< '{}' > "$temporary"
      if ! cmp -s "$temporary" "$settings"; then mv "$temporary" "$settings"; fi
    '';
  };
  # Claude Code rewrites settings.json, so merge the managed keys into it.
  claudeSettings.attribution = {
    commit = "";
    pr = "";
  };
  configureClaudeSettings = pkgs.writeShellApplication {
    name = "configure-claude-settings";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      umask 077
      directory="$HOME/.claude"
      mkdir -p "$directory"
      settings="$directory/settings.json"
      input=/dev/stdin
      if [[ -s "$settings" ]]; then input="$settings"; fi
      temporary=$(mktemp "$directory/.settings.XXXXXX")
      trap 'rm -f "$temporary"' EXIT
      jq --argjson managed ${lib.escapeShellArg (builtins.toJSON claudeSettings)} \
        '. * $managed' "$input" <<< '{}' > "$temporary"
      if ! cmp -s "$temporary" "$settings"; then mv "$temporary" "$settings"; fi
    '';
  };
in
{
  home.packages = [
    dotfilesPackages.antigravity-cli
    dotfilesPackages.claude-code
    dotfilesPackages.t3code
    dotfilesPackages.workstation-tools
  ];

  home.activation.configureAiMcp = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe configureAiMcp}
  '';
  home.activation.configureClaudeSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe configureClaudeSettings}
  '';
  home.activation.configureT3Typography = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe configureT3Typography}
  '';

  # Share the same immutable, pinned skill directories across Codex, Claude and Antigravity.
  home.file =
    lib.foldlAttrs
      (
        files: name: source:
        files
        // {
          ".agents/skills/${name}".source = source;
          ".claude/skills/${name}".source = source;
          # Materialize real skill directories so Antigravity's directory scan sees them.
          ".gemini/config/skills/${name}" = {
            inherit source;
            recursive = true;
          };
        }
      )
      { }
      (
        agentSkillSources
        // lib.genAttrs dotfilesPackages.pstack.skillNames (name: "${dotfilesPackages.pstack}/${name}")
        // lib.genAttrs dotfilesPackages.tstack.skillNames (name: "${dotfilesPackages.tstack}/${name}")
        // {
          gh-stack = pkgsUnstable.gh-stack.src + "/skills/gh-stack";
          neon-loop = ../assets/skills/neon-loop;
          t3-completion-notifier = ../assets/skills/t3-completion-notifier;
          temporary-resources = ../assets/skills/temporary-resources;
          work-tailnet = ../assets/skills/work-tailnet;
          worktree-audit = dotfilesPackages.worktree-audit;
        }
      );
}
