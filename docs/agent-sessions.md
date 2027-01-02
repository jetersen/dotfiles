# Agent session backups

The [shared backup module](../nixos/system/agent-observability.nix) defines the
`agent-backup` user service and daily timer for [Rocket](../nixos/hosts/rocket/default.nix)
and [Mini](../nixos/hosts/mini/default.nix). Deploy through the normal NixOS
cache and upgrade pipeline.

Rocket requires `/media/games` to be mounted. Mini stages backups under
`~/.local/state/agent-observability/backup`. Application state remains outside
the Nix store. T3 retains its separate idle-update policy.

## Backup prerequisites

Keep the iac checkout at `/home/joseph/git/iac` on both hosts, including the
[Varlock schema](../.env.schema) and its provider dependencies. The user service
needs noninteractive access to the S3 credentials and separate Kopia password.
Initialize each host's Kopia repository under its own S3 prefix (`agents/rocket/`
or `agents/mini/`) before enabling its timer. If a connection fails, do not
silently create a replacement repository.
Retain S3 access and the repository password independently of the machine.

The backup creates a consistent online SQLite snapshot, validates it, and stores
a manifest with the checksum and project, thread, and message counts. It also
snapshots the configured transcript and attachment roots. Working trees and
unrelated application state are outside this backup.

## Recovery

Restore into a separate private scratch directory first. Run SQLite
`PRAGMA quick_check` and verify the checksum and counts against the snapshot
manifest. Preserve the matching environment ID. Stop T3 before replacing its
live database; restore attachments and agent transcripts to their original
roots.
