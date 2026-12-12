---
name: worktree-audit
description: Inventory Git checkouts and linked worktrees, find unfinished or superseded work, and assess cleanup candidates. Use for worktree audits and before requested cleanup.
---

# Worktree audit

Run this skill's `scripts/audit [--base REF] [REPO ...]` with the requested
repository paths. It defaults to the current repository and the cached
`origin/HEAD`. For fleet audits enumerate primary repositories in scope first.

For disk cleanup, add `--storage` to measure common build directories. Check
their contents before cleanup. Btrfs exclusive bytes exclude shared extents.
Compression and sharing make the final free-space change hard to predict.

The script returns one JSON record per checkout. By default it reads local Git and T3
metadata only. Report errors and gaps. No classification authorizes deletion.

- Keep primary, current, locked, in-use and unfinished worktrees. Inspect
  untracked and ignored content before treating anything as disposable.
- Confirm T3 ownership, pinned threads and activity on the owning machine.
  No local match does not establish inactivity.
- Compare `wt list --format=json` with the actual base, current remote head
  and PR state on the authoritative forge. Check open PRs and stack dependents.
  Closed PRs and deleted remote branches do not prove integration.
- For rewritten history, inspect the final diff and landed change. Matching
  paths can indicate a squash or rebase. Review commits absent from cached
  remotes, detached heads and superseded changes individually.

Group results by unfinished work, likely cleanup candidates and unresolved
checks. For requested cleanup, recheck each target and ownership immediately
before removal. Preserve branches and user files unless their removal is in
scope. Avoid forced removal. Re-list to confirm the result.
