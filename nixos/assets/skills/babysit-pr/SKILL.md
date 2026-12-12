---
name: babysit-pr
description: Monitor a pull request through review and CI when asked to watch or babysit it.
---

# Babysit a PR

Check the current head, existing feedback, branch rules and workflow triggers.
Wait only for checks and reviews the repository requires or the user requests.
Treat optional bot feedback as advice. If the repo has no PR CI, use its
normal verification path. Investigate missing required checks.

GitHub can report `REVIEW_REQUIRED` even for exempt teams. Before waiting,
check the base branch's active rulesets and classic protection. Match the
merging account's team IDs to each applicable ruleset's `bypass_actors`.
An explicit `exempt` entry covers only that ruleset. Never infer exemption
from admin access or mergeability. Honor human change requests regardless.
When authorized and all remaining requirements pass, use the normal merge.

Fix real defects within scope. Distinguish CI flakes from regressions.
Use `leaving-pr-comments` for authorized replies. Explain dismissed findings
before resolving their threads.

## Waiting

Use one watcher per PR. In T3, only the owning thread calls
`watch_pull_request` and ends its turn. Delegated children never watch.
Reassess on each wake. Unwatch before handoff or asking a question.

Elsewhere, use this skill's `scripts/pr-wait <pr> [--repo owner/name]`.
Default `ready` returns control on `REVIEW_REQUIRED` for the exemption check.
Use `--until green` for CI alone or `--until any-change` for an outstanding
review. Exit 1 needs attention, including when a required check hasn't
appeared after five minutes. Never run a separate polling loop.

Before handoff or an authorized merge, fetch and recheck the head, base,
checks, reviews and mergeability. Update and reverify if behind or conflicting.
Ask before closing a superseded PR unless already authorized.
Merge only when requested.
