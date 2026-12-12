---
name: babysit-pr
description: Monitor a pull request through review and CI when asked to watch or babysit it.
---

# Babysit a PR

Check the latest head, existing comments, branch rules and workflow triggers.
Distinguish required checks, expected reviews and post-merge jobs. If no PR
checks apply, use the repository's verification path. An empty check list
alone proves nothing. Investigate missing required checks.

## Waiting

Handle current findings first. Wait only for expected checks or reviews,
or an explicit monitoring request. Use one watcher per PR. Never poll manually.

In T3, only the owning thread calls `watch_pull_request` and ends its turn.
Delegated children never watch. Reassess on each wake. Unwatch before handoff
or asking a question. If a read fails, check GitHub rate limits before retrying.
REST may still work when GraphQL is exhausted.

Elsewhere, run this skill's `scripts/pr-wait <pr> [--repo owner/name]`
with the appropriate `--until` mode. In Claude Code use Monitor if available.

- `green` waits for required checks, or all CI checks if none are required.
- `ready` also expects Greptile or Macroscope and no unresolved threads.
- `any-change` waits for the next event, including review-only workflows.

Exit 0 means the selected event occurred or the PR merged. Exit 1 needs
attention, including when no CI checks appear or a required check is missing
after five minutes. Check what should run before restarting. Exit 2 indicates
bad input or another watcher. Resume after pushes while work remains. Stay quiet when an event needs no action.

## Reviews and landing

Verify feedback against the current code. Fix real defects within scope.
Distinguish CI flakes from regressions. Read applicable Macroscope rules.
CodeRabbit is advisory unless required by branch protection. Use
`leaving-pr-comments` for authorized replies. Explain dismissed findings
before resolving their threads.

Before handoff or an authorized merge, fetch and recheck the head, base,
checks, reviews and mergeability. Update and reverify if behind, conflicting
or affected by overlapping base changes. If superseded, stop watching and
ask before closing unless already authorized. Merge only when requested.
