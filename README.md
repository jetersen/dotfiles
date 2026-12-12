# Dotfiles

NixOS and Home Manager configuration for my workstations.

## Installation

Use the [host configuration](nixos/hosts/) for hardware and storage settings.
Verify disk IDs before running Disko. For systems that reuse existing
partitions, follow the [storage and recovery guide](docs/rocket-recovery.md).

To build a configuration locally, replace `HOST` with its flake configuration name:

```sh
nix build .#nixosConfigurations.HOST.config.system.build.toplevel
```

## Desktop and development

The desktop uses Niri and Dux. Shared shortcuts live in the
[Niri configuration](nixos/assets/config/niri/cfg/keybinds.kdl).
Run `unlock-keyring` from a terminal if an app needs stored credentials.

Rocket's dictation model is available at `~/.local/share/whisper/model.bin`.
Home Manager updates this symlink when the configured Whisper model changes.

[Home Manager](nixos/home/development.nix) defines the global development tools.
Use direnv or a Nix development shell for project-specific toolchains:

```sh
nix develop .#python
```

For SSO from a terminal without a desktop session, open the browser on another
Tailscale-connected workstation and copy the login back:

```sh
argocd-remote-sso framework --server argocd.moviestarplanet.tech
kargo-remote-sso framework --server kargo.moviestarplanet.tech
```

Both helpers accept `--copy-only` to reuse the remote login. Kargo uses callback
port 8086 by default; override it with `--port` if needed.

Home Manager shares [agent skills](nixos/assets/skills) between Codex and Claude.
Renovate tracks [tstack](https://github.com/t3dotgg/tstack) and
[pstack](https://github.com/cursor/plugins/tree/main/pstack) as pinned flake inputs.
The [tstack](nixos/packages/tstack.nix) and [pstack](nixos/packages/pstack.nix)
packages select individual skills. Use [patches](nixos/patches) for targeted
changes and local instructions for workflows that differ substantially from upstream.

Run `~/.agents/skills/worktree-audit/scripts/audit [--base REF] [REPO ...]`
for a read-only inventory of local Git worktrees and T3 associations. It uses
cached remote refs and defaults to `origin/HEAD`. Check live PRs before cleanup.
Run `nix build .#pstack .#tstack .#worktree-audit --no-link` to apply the
patches and test the watcher and audit tool.

On both workstations, Git sets `agent.work` for the same remotes that select
the work email. The shared instructions direct agents to read the private
`~/.config/ai/work.md` only in those repositories and their worktrees.
Check the selection with `git config --bool --get agent.work`.

## Automatic deployment

Hosts follow Forgejo's `main` branch. CI tests and builds each revision,
publishes missing build outputs to Attic, and notifies the hosts once the
revision is ready.

Each host resolves and pins a revision before upgrading. If it selects a
different system, Nix downloads the missing paths from the configured binary
caches and activates the resulting system. A failed download leaves the
current system running for a later retry. Upgrades leave rebooting to the
operator and retain local generations for rollback.

To check for an update manually, run `sudo systemctl start nixos-upgrade.service`.
View the result with `journalctl -u nixos-upgrade.service`.

## Tailnet DNS

The shared Tailscale daemon manages DNS for both attached tailnets through
systemd-resolved. NetworkManager supplies the network's DNS servers to resolved;
Tailscale reads that underlay configuration and adds the tailnets' DNS policy.
`/etc/resolv.conf` stays linked to resolved's stub resolver, including across
NixOS activation and Tailscale restarts.

Framework uses the homelab's filtering resolvers for public DNS. If a public
lookup fails and the homelab also fails a separate health check, Framework
retries the lookup using DNS from its current network. Fallback answers expire
within one second so new lookups can return to homelab filtering when it
recovers. Homelab, work and MagicDNS names stay on their configured resolvers.
