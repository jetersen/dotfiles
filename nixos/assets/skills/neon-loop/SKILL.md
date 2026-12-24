---
name: neon-loop
description: Run independent Gemini Neon review rounds when requested or required by the landing workflow.
---

# Neon review

Check the working tree and fetch the base. For a PR, verify the local branch
matches its head plus only the intended changes. Review from the merge base
with the actual target branch through the working tree, including untracked
files. Isolate unrelated edits without disturbing them. Run relevant checks
first and disclose any gaps.

## Reviewer

Use one Neon reviewer per round. In T3, use `orchestrator_capabilities` to
choose the latest Gemini Neon unless a version was requested. Start each round with
a fresh `delegate_task` (review, async), save its task ID and follow its
returned instructions. Outside T3 use an available native Neon reviewer.
Never substitute another model. If unavailable, report the blocker.

Give the reviewer the absolute repository path, base SHA, diff scope,
intent, constraints and check results. Request read-only review without
subagents or external actions. Keep the diff stable during review.
Ask for APPROVE or CHANGES with stable finding IDs, locations, evidence,
severity and suggested fixes. Judge severity by impact and likelihood.
Rare data loss or access failures can block landing.
For a proposed permanent test, identify the regression existing checks miss.

## Rounds

Review the complete change once. Track each finding and disposition.
Verify claims independently. Fix substantiated issues with the smallest
appropriate change, rerun affected checks and explain disagreements.
Preserve the user's design decisions. Surface material departures before acting.

Recheck changed behavior and open findings only. Supply the original scope,
delta and prior decisions. Stop for approval or nits alone. Documentation
or formatting changes alone need no further round.

Limit review to three rounds. Extend to five for unresolved, evidenced
security, data loss or concurrency risks, or as requested. A timeout,
persistent dispute or exhausted budget gives no approval. Report unresolved
risks for a decision.

Push only after agreement on the current behavior and when authorized.
For approved PR updates, add this line above the model credit using the
actual round count and verified model display name.

`Reviewed with neon-loop: <N> rounds with <model display name>. Verdict: approved.`

Summarize resulting changes and remaining concerns.
