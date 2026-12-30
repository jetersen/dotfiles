# shellcheck shell=bash
# Git supplies the outgoing objects on stdin. The checkout can be dirty or on another branch.
[[ $1 == origin ]] || exit 0
while read -r _ revision destination previous; do
  [[ $destination == refs/heads/main && ! $revision =~ ^0+$ ]] || continue
  if [[ ! $previous =~ ^0+$ ]]; then
    git diff --check "$previous" "$revision" --
    if git diff --quiet "$previous" "$revision" -- . ':!README.md' ':!docs/**' ':!AGENTS.md' ':!CLAUDE.md'; then
      continue
    fi
  fi
  echo "Checking dotfiles $revision for Framework and Rocket" >&2
  flake="git+file://$PWD?rev=$revision"
  nix build --no-link --no-update-lock-file --keep-going "$flake#preflight" </dev/null
done
