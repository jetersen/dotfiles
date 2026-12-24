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
  # Avoid serializing independent evaluations on the same flake cache lock.
  jobs=()
  for host in framework rocket; do
    nix eval --raw --no-update-lock-file --option eval-cache false \
      "$flake#nixosConfigurations.$host.config.system.build.toplevel.drvPath" </dev/null >/dev/null &
    jobs+=("$!")
  done
  nix build --no-link --no-update-lock-file --keep-going "$flake#ci-checks" </dev/null &
  jobs+=("$!")
  failed=0
  for job in "${jobs[@]}"; do
    wait "$job" || failed=1
  done
  (( failed == 0 )) || exit 1
done
