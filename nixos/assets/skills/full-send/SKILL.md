---
name: full-send
description: Complete and land a change unattended when the user explicitly requests “full send”.
---

# Full send

Follow the repository's landing workflow. Full send authorizes merging the
requested change, rebasing its PR branch with `--force-with-lease`, and the
testing needed to demonstrate the result. Respect branch protection and
any narrower user instructions.

Use existing tests and direct evidence proportional to risk. This request
covers running the app, browsers, simulators and devices for in-scope testing
even where the project normally asks first. Use `temporary-resources` before
provisioning disposable infrastructure. Production changes, deleting user data
and unrelated external actions need separate authorization.

Use `sol-loop` when requested or warranted by risk. Preserve the agreed design
through review. Fix substantiated findings and recheck changed behavior.

For PRs, use `file-pr` and `babysit-pr`. On the latest head, verify required
checks and reviews, address unresolved findings and confirm mergeability
against the current base. Never merge with an outstanding human request
for changes, even when reviews are optional. Use the repository's merge
method and follow any queue through completion. Never bypass protections.

For established direct pushes, follow the repository's checks and push
a fast-forward update. Never force-push the default branch.

Clean up test resources even on failure. If blocked by a decision, missing
proof or permission, use the harness question tool. Leave unverified work
unmerged. Report the resulting revision, PR if applicable, meaningful evidence
and any remaining issue.
