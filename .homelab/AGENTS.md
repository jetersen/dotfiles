# AGENTS.md

## Kubernetes

- Use kube context `homelab` for cluster operations.
- Size Kubernetes CPU requests for measured normal demand, including init containers and sidecars, and omit CPU limits. Prefer CPU overcommit for homelab capacity while retaining control-plane and latency-sensitive reservations. Check chart and operator defaults so quotas are not reintroduced. Omit Docker CPU quotas too; preserve intentional memory limits and CPU scheduling weights.

## GitOps

- Prefer GitOps through this repo's `kubernetes/` manifests.
- Routine homelab deployments, commits, and Flux pushes need no separate approval when completing a requested task.
- Ask before destructive, data-affecting, broad, or hard-to-reverse changes; explain impact and rollback.

## Image and chart upgrades

- Apply application, chart, and image upgrades one at a time. After each upgrade, verify affected workloads are ready, nodes remain `Ready=True` with `DiskPressure=False`, and image-filesystem free space can accommodate the next planned pulls before proceeding. Treat CI render success as manifest validation only, not proof of live readiness.

## ExternalDNS

- Do not assume `--dry-run` suppresses writes through webhook providers. Never simulate changed or empty desired record sets against a live webhook unless write suppression is independently verified. Use saved records and offline comparisons for ownership audits.

## Git

- Use conventional commits.
- Keep history linear: rebase onto upstream and never create merge commits.
- Require fast-forward-only merges in Forgejo. Keep Renovate on `rebaseWhen: "behind-base-branch"` and `automergeStrategy: "auto"`, and preserve its bot author and committer.
- Amending local commits and force-pushing amended or rebased commits are permitted. Fetch and inspect remote changes first, preserve unrelated work, and use `--force-with-lease` for force pushes.
- Keep one-off setup, migration, inspection, and recovery helpers outside the repository. Commit scripts only when maintained automation or deployed workloads require them.

## Documentation

- Treat committed files as public. Document durable setup, design constraints, and recovery requirements. Link to maintained configuration for exact settings and mappings. Omit deployment inventories and personal usage details.
- Check claims against current sources and review diffs for accuracy and unnecessary disclosure. Describe configured behavior without implying verified operation, security, or recoverability.
- Update existing guidance and report task progress and validation in the conversation. Create separate operational records only when explicitly requested. Retain recovery material required by maintained procedures.

## Talos

- Capture raw machine configs, diffs, and all `talosctl rotate-ca` output privately, including dry runs. Decode serialized multi-document machineconfig specs, validate mapping types, and report only selected non-secret fields. Keep interactive enrollment URLs out of terminal output and repository files.
- Rotate credentials with focused patches and supported trust transitions. Sync encrypted generator secrets and local client configs afterward.
- After Kubernetes CA rotation, remove retired certificates from both bundles in `kube-system/extension-apiserver-authentication` and verify they stay absent.
- Before retiring an encryption key, keep decryption overlap, force storage rewrites, and verify stored ciphertext uses the replacement key. Clean up temporary metadata and retain encrypted recovery copies needed for older backups.

## TrueNAS

- Use the JSON-RPC 2.0 API over encrypted WebSocket at `wss://<host>/api/current`.
- Verify the installed TrueNAS version and authentication and method schemas in the NAS's served `/api/docs/current/` documentation before calling APIs.
- Read the Varlock skill and inject `TRUENAS_HOST` and `TRUENAS_TOKEN` with `npm exec -- varlock run -- <command>`. Keep credentials out of command arguments, logs, and agent output; do not read secret environment files.
- Verify TLS using a trusted certificate and matching hostname. If the NAS has a self-signed certificate, inspect it first and keep any temporary verification bypass scoped to the specific client connection; report that limitation.
- Inspection is read-only. Do not start tests, scrubs, upgrades, or change NAS configuration without authorization for that action.
