# Agent session backups

The Rocket [host module](../nixos/hosts/rocket/agent-observability.nix) owns the
`agent-backup` user service and timer. Deploy through the normal NixOS cache and
upgrade pipeline.

Keep the data filesystem mounted before backups run. Application state remains
outside the Nix store. T3 retains its separate idle-update policy.

## Backup prerequisites

Keep the homelab checkout and its Varlock schema and provider dependencies
available at the path declared in the service. Configure its existing S3
credentials and separate Kopia password in the secret provider. Initialize the
isolated agent repository prefix before enabling the backup timer. Do not
silently create a replacement repository when an existing connection fails.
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
