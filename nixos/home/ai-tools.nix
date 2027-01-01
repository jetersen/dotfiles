{
  agentSkillSources,
  dotfilesPackages,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  jsonMerge = import ../lib/json-merge.nix { inherit lib pkgs; };
  workEnabled = osConfig.dotfiles.work.enable;
  virtualSpacesEnabled = osConfig.dotfiles.virtualSpaces.enable;
  mcpPolicy = {
    remove =
      lib.optional (!workEnabled) "victorialogs" ++ lib.optional (!virtualSpacesEnabled) "desktop";
    servers =
      lib.optionalAttrs workEnabled {
        victorialogs = {
          type = "http";
          urlFile = osConfig.sops.secrets.victorialogs-mcp-url.path;
        };
      }
      // lib.optionalAttrs virtualSpacesEnabled {
        desktop = {
          type = "stdio";
          command = "${dotfilesPackages.virtual-spaces}/bin/desktop-mcp";
          args = [ ];
          defaultToolsApprovalMode = "approve";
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
  configureT3Typography = jsonMerge.mkApp {
    name = "configure-t3-typography";
    target = "$HOME/.t3/userdata/client-settings.json";
    private = true;
    filter = ". + $overlay[0]";
    overlay = {
      fontFamilyComposer = t3FontFamily;
      fontFamilySans = t3FontFamily;
    };
  };
  # Claude Code rewrites settings.json, so merge the managed keys into it.
  configureClaudeSettings = jsonMerge.mkApp {
    name = "configure-claude-settings";
    target = "$HOME/.claude/settings.json";
    private = true;
    overlay.attribution = {
      commit = "";
      pr = "";
    };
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

  # Share global agent rules and immutable, pinned skill directories across Codex, Claude and Antigravity.
  home.file = {
    ".claude/CLAUDE.md" = {
      source = ../assets/ai/AGENTS.md;
      force = true;
    };
    ".codex/AGENTS.md" = {
      source = ../assets/ai/AGENTS.md;
      force = true;
    };
    ".gemini/GEMINI.md" = {
      source = ../assets/ai/AGENTS.md;
      force = true;
    };
  }
  //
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
          inherit (dotfilesPackages) worktree-audit;
          gh-stack = pkgs.gh-stack.src + "/skills/gh-stack";
          neon-loop = ../assets/skills/neon-loop;
          t3-completion-notifier = ../assets/skills/t3-completion-notifier;
          temporary-resources = ../assets/skills/temporary-resources;
          work-tailnet = ../assets/skills/work-tailnet;
        }
      );
}
