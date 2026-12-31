# Dotfiles

- Use the existing checkout. Default to `main` and fast-forward it from
  `origin/main` before editing. Create branches or worktrees only on request.
- Use Conventional Commits. Push linear history to Forgejo's `origin/main`.
  Forgejo mirrors to GitHub. All hosts follow `main`.
- Update dependencies and lock files without asking, including when a stale pin
  blocks an unrelated build or deployment. Refresh the affected inputs, verify
  the changes and push.
- Preserve Renovate's author and committer as
  `renovate[bot] <29139614+renovate[bot]@users.noreply.github.com>`.
  Keep `automergeStrategy: "auto"` and Forgejo's `fast-forward-only` merge
  style. Let Renovate rebase outdated branches.

## Deployment

- Use `ssh framework` or `ssh rocket`. Check `tailscale status` for offline
  peers. Login shell is Bash (interactive terminals launch Fish), so
  non-interactive `ssh <host>` commands run POSIX Bash directly.
- Run `git diff --check` and relevant checks. For routine shipping, confirm the
  push and flag known failures. CI handles deployment.
- When asked to deploy or verify, follow CI, Attic and `nixos-upgrade.service`
  on each target. A newer revision qualifies if it includes the requested
  changes. Verify the result and report which hosts updated.
- For a manual retry, start `nixos-upgrade.service` on the target. Explain
  before using local `nixos-rebuild` for fallback, requested testing or recovery.

## System configuration

- Generate hardware configuration on the target. Verify persistent disk IDs
  before Disko installation. Keep hardware and disk identities host-specific.
- Keep plaintext secrets and private keys out of Nix expressions and the
  Nix store. Deploy secrets with sops-nix.
- Keep NixOS and Home Manager state versions unchanged during package updates.
- Preserve machine-specific settings, additional bars and tracked themes when
  changing Dux configuration.
