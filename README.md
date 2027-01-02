# iac

This repository manages my workstations and homelab.

| Area | Start here |
| --- | --- |
| NixOS and Home Manager | [Hosts](nixos/hosts/), [features](nixos/modules/), [packages](nixos/packages/) and [patches](nixos/patches/) |
| Kubernetes | [Cluster bootstrap](kubernetes/README.md), [Talos](kubernetes/talos/README.md) and [apps](kubernetes/apps/) |
| Pulumi | [TrueNAS](infrastructure/truenas/) and [backups](infrastructure/backup/) |
| DNSControl | [DNS](infrastructure/dns/) and [networking](NETWORKING.md) |
| Automation | [Forgejo](infrastructure/forgejo/), [Renovate](infrastructure/renovate/) and [CI](.ci/README.md) |

The [flake](flake.nix) discovers every Nix file in [nixos/modules](nixos/modules/).
Each Dendritic feature can contribute to the same host, Home Manager profile
or package set. Keep reusable implementations in [system](nixos/system/) and
[home](nixos/home/). Register machines in [hosts.nix](nixos/modules/hosts.nix).

## Publishing Homelab changes

Work in this checkout. [Forgejo publishes Flux](.forgejo/workflows/publish-oci.yaml)
directly from `iac/main`. The cluster pulls `jetersen/iac/flux:main`. Its
`homelab` source name is a local Kubernetes reference. A change merged only
in Homelab reaches Flux after it is imported and pushed to `iac/main`.

The [Homelab deployment repository](https://forgejo.jetersen.dev/jetersen/homelab)
retains the workload image registry, runners, credentials, release tags and existing PRs.
Its [Forgejo workflows](.homelab/.forgejo/workflows/) run there. The
[sync script](scripts/sync-homelab) maps the shared paths and its separate
settings back to their original locations.

1. Start on a clean `main` with `git pull --ff-only origin main` and
   `scripts/sync-homelab pull` to include upstream changes such as Renovate merges.
2. Commit changes and run `scripts/sync-homelab check` to check the deployment history.
3. Run `git push origin main`, then `scripts/sync-homelab push` to publish
   the Homelab files from the pushed revision. A NixOS-only change creates no
   Homelab commit. Diverged histories stop the sync.

Run `bash tests/sync-homelab.sh` to test both directions using local repositories.

## Installation

Use the [host configuration](nixos/hosts/) for hardware and storage settings.
Verify disk IDs and existing partitions before running Disko.

To build a configuration locally, replace `HOST` with its flake configuration name:

```sh
nix build .#nixosConfigurations.HOST.config.system.build.toplevel
```

## Desktop and development

The desktop uses Niri and Dux. Shared shortcuts live in the
[Niri configuration](nixos/assets/config/niri/cfg/keybinds.kdl).
Run `unlock-keyring` from a terminal if an app needs stored credentials.

Dux picks a random image from `~/Pictures/Wallpapers` every hour. Edit
[the wallpaper list](nixos/home/wallpapers.nix) to change the collection.
Run `nix run .#check-wallpapers` to download each source directly and verify
its SHA-256. The separate [Wallpaper sources workflow](.forgejo/workflows/wallpapers.yaml)
runs every Monday and on changes to the list or checker. Failures appear in
Forgejo Actions and leave deployment independent of the source check.

Select **Dux** in T3 Code under **Settings → Appearance** to follow the
wallpaper colors. Dux publishes both light and dark palettes through Matugen
on each wallpaper change. Choosing another theme stops the sync for that client.
Chat code blocks use [CSS rules](nixos/home/t3code-theme.nix) that match T3's
inline syntax colors. Recheck the dark and light token colors when upgrading T3
if highlighting stops following the wallpaper.

Rocket's dictation model is available at `~/.local/share/whisper/model.bin`.
Home Manager updates this symlink when the configured Whisper model changes.

[Home Manager](nixos/home/development.nix) defines the global development tools.
Use direnv or a Nix development shell for project-specific toolchains:

```sh
nix develop .#python
```

Run `nix build --no-link .#agent-idle-update .#microfetch .#session-tools .#workstation-tools` to check the local
Rust code. These builds run rustfmt, Clippy with warnings denied, cargo-machete
and the native tests.

[Home Manager](nixos/home/codex.nix) installs the Nix-packaged Codex CLI and
disables daemon auto-start. Standalone Codex runs in-process. [T3 Code](nixos/home/t3code.nix)
launches its own Codex app server over stdio. The `t3code-idle-update` timer
applies staged updates to the T3 Code server when it is idle.

Home Manager shares [agent skills](nixos/assets/skills) across Codex, Claude and Antigravity.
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

## Automatic deployment

For pushes to `origin/main` from `~/git/iac`, Home Manager adds a Git
hook alongside Git LFS. It checks the outgoing diff, evaluates the systems
and builds the Nix checks for the exact commit. Documentation-only pushes
skip the local Nix step. Run `nix build --no-link --no-update-lock-file .#preflight`
to check the current tree before committing.

Forgejo plans each system and the checks in parallel, then builds them together.
During the build it probes the previous systems’ cache paths. Only fresh results from the same
run with matching references count toward the new closure. CI verifies the
remaining binaries before notifying the hosts if the commit still heads `main`.
After notification, changes to development inputs trigger a separate cache
warm-up for development shells and compiled pc2mqtt dependencies.

Each host pins the current revision and looks up the published store path in
that revision’s Forgejo build log. The path is a hint. Before switching, Nix
verifies the system signature and contents, and the updater checks the host
and revision embedded in that system. Missing or invalid hints fall back to
evaluating the pinned flake with local builds disabled. A failed download
leaves the current system running for a later retry. Upgrades leave rebooting to the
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
