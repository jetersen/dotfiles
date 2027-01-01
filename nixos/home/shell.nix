{
  config,
  lib,
  pkgs,
  powershellModules,
  dotfilesPackages,
  ...
}:
let
  aliases = {
    d = "docker";
    dc = "docker compose";
    g = "git";
    vi = "nvim";
    vim = "nvim";
    ls = "eza --color=always --group-directories-first";
    l = "eza -1 --color=always --group-directories-first --all";
    ll = "eza --binary --group --header --all --long --links --classify --group-directories-first";
    rimraf = "rm -rf";
    myip = "curl -sSfL -w '\\n' https://api.ipify.org";
    myip6 = "curl -sSfL -w '\\n' https://api6.ipify.org";
    cc = "claude --dangerously-skip-permissions";
    cx = "codex --dangerously-bypass-approvals-and-sandbox";
  };
  agentShellGuard = ''
    if [[ -n ''${CLAUDECODE:-''${CODEX_THREAD_ID:-''${T3_THREAD_ID:-''${T3_ENVIRONMENT_ID:-}}}} || ! -t 1 ]]; then
      unalias cc cx d dc g l ll ls vi vim rimraf 2>/dev/null || true
    fi
  '';
  shellHelpers = [
    (pkgs.writeShellApplication {
      name = "open";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.xdg-utils
      ];
      text = ''
        nohup xdg-open "$@" </dev/null >/dev/null 2>&1 &
      '';
    })
    (pkgs.writeShellApplication {
      name = "dotfile";
      runtimeInputs = [ pkgs.xdg-utils ];
      text = ''
        exec xdg-open https://forgejo.jetersen.dev/jetersen/dotfiles
      '';
    })
    (pkgs.writeShellApplication {
      name = "clean-sln";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.fd
      ];
      text = ''
        exec fd -HI -t d '^(\.vs|bin|obj)$' -x rm -rf
      '';
    })
    (pkgs.writeShellApplication {
      name = "hostfile";
      text = ''
        exec sudoedit /etc/hosts
      '';
    })
    (pkgs.writeShellApplication {
      name = "dcid";
      text = ''
        exec docker ps -l -q
      '';
    })
    (pkgs.writeShellApplication {
      name = "dprune";
      text = ''
        exec docker system prune "$@"
      '';
    })
    (pkgs.writeShellApplication {
      name = "dip";
      text = ''
        exec docker inspect --format '{{range .NetworkSettings.Networks}}{{println .IPAddress}}{{end}}' "$1"
      '';
    })
    (pkgs.writeShellApplication {
      name = "github-auto-merge";
      runtimeInputs = [ pkgs.gh ];
      text = ''
        fields="number,autoMergeRequest,reviewDecision"
        row_filter='[.number, (.reviewDecision | if . == null or . == "" then "NONE" else . end), (.autoMergeRequest | length)] | map(tostring) | join("|")'
        if [[ $# -gt 0 ]]; then
          prs=$(gh pr list --author "$1" --json "$fields" --jq ".[] | $row_filter")
        else
          prs=$(gh pr list --json "$fields,author" --jq "[.[] | select(.author.is_bot)] | .[] | $row_filter")
        fi
        my_login=$(gh api user --jq '.login')
        while IFS='|' read -r pr review_decision has_auto_merge; do
          [[ -z "$pr" ]] && continue
          if [[ "$review_decision" != "APPROVED" ]]; then
            approved=$(gh api "repos/{owner}/{repo}/pulls/$pr/reviews" --jq "[.[] | select(.user.login == \"$my_login\" and .state == \"APPROVED\")] | length")
            if [[ "$approved" -eq 0 ]]; then
              gh pr review "$pr" --approve
            fi
          fi
          if [[ "$has_auto_merge" -eq 0 ]]; then
            gh pr merge "$pr" --rebase --auto
          fi
        done <<< "$prs"
      '';
    })
  ];
in
{
  home.packages = [
    pkgs.worktrunk
    dotfilesPackages.microfetch
  ]
  ++ shellHelpers;
  home.sessionVariables = {
    SUDO_EDITOR = "nvim";
    PACKAGEOUTPUTPATH = "${config.home.homeDirectory}/.nuget/local";
  };
  home.sessionPath = [
    "${config.home.homeDirectory}/.local/bin"
    "${config.home.homeDirectory}/go/bin"
    "${config.home.homeDirectory}/.krew/bin"
  ];
  programs.bash = {
    enable = true;
    shellAliases = aliases;
    initExtra = ''
      export CDPATH="$HOME/git"
      source ${./shell/bash.sh}
      eval "$(${lib.getExe pkgs.worktrunk} config shell init bash)"
      if [[ $TERM == alacritty && -t 1 ]]; then
        ${lib.getExe dotfilesPackages.microfetch}
      fi
      ${agentShellGuard}
    '';
  };
  programs.zsh = {
    enable = true;
    shellAliases = aliases;
    initContent = lib.mkMerge [
      ''
        export CDPATH="$HOME/git"
        source ${./shell/bash.sh}
        eval "$(${lib.getExe pkgs.worktrunk} config shell init zsh)"
        if [[ $TERM == alacritty && -t 1 ]]; then
          ${lib.getExe dotfilesPackages.microfetch}
        fi
      ''
      (lib.mkAfter ''
        if [[ -n ''${CLAUDECODE:-''${CODEX_THREAD_ID:-''${T3_THREAD_ID:-''${T3_ENVIRONMENT_ID:-}}}} || ! -t 1 ]]; then
          setopt no_nomatch
          unalias cc cx d dc g l ll ls vi vim rimraf 2>/dev/null || true
        fi
      '')
    ];
  };
  programs.fish = {
    enable = true;
    shellAliases = aliases;
    interactiveShellInit = ''
      set -g fish_greeting
      set -gx CDPATH $HOME/git
      source ${./shell/fish.fish}
      ${lib.getExe pkgs.worktrunk} config shell init fish | source
      if test "$TERM" = alacritty; and isatty stdout
        ${lib.getExe dotfilesPackages.microfetch}
      end
    '';
  };
  xdg.configFile."powershell/profile.ps1".text = lib.mkBefore (
    builtins.readFile ./shell/profile.ps1
    + ''
      & '${lib.getExe pkgs.worktrunk}' config shell init powershell | Out-String | Invoke-Expression

      if ($env:TERM -eq 'alacritty' -and -not [Console]::IsOutputRedirected) {
        & '${lib.getExe dotfilesPackages.microfetch}'
      }
    ''
  );
  xdg.configFile."shell/clone.bash".source = ./shell/clone.bash;
  xdg.configFile."shell/clone.fish".source = ./shell/clone.fish;
  xdg.configFile."shell/clone.ps1".source = ./shell/clone.ps1;
  xdg.dataFile = lib.mapAttrs' (
    name: source: lib.nameValuePair "powershell/Modules/${name}" { inherit source; }
  ) powershellModules;
}
