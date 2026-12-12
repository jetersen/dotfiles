---
name: full-stop
description: Prepare a PR without merging when the user explicitly requests the “full stop” workflow. Ignore conversational emphasis and ordinary requests to stop.
---

# Full stop

Read the `full-send` skill and follow it through testing, review, cleanup
and PR readiness. Its testing and PR branch permissions apply. Always use
a PR, including in repositories that normally push directly.

Never merge, enable auto-merge, enter a merge queue, push to the default
branch or delegate those actions. Disable auto-merge and remove this PR
from any merge queue before work begins. Recheck before each push. Report
any intervention and stop if automatic merging cannot be prevented.

Before handoff, check the live head, base, checks, reviews and mergeability.
Confirm the PR is open, ready for review and awaiting manual merge. If someone
else merged it, report that. In T3, unwatch before handoff or a question.

Give the PR link, final head and readiness. Identify any missing approval,
blocker or risk.
