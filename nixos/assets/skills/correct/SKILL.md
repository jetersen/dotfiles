---
name: correct
description: Investigate recurring agent mistakes in a repository and prevent recurrence when asked for a systemic fix. Skip ordinary corrections and one-off bugs.
---

# Correct

Find independent occurrences in commits, reviews, checks or relevant sessions.
Confirm they share a cause and still apply. Follow the examples and tooling
an agent actually encounters. Check whether the intended workflow is usable.

Prefer removing the misleading example, duplicate source of truth or invalid
state. Otherwise use existing types, tooling or a focused behavioral test.
Choose the smallest effective fix. Reserve written guidance for decisions
that require judgment. Avoid new dependencies and CI gates for isolated cases.

For an audit, recommend changes only. When implementation is in scope, verify
the fix against a real past failure and a legitimate use case. Show what now
prevents recurrence and what still depends on judgment. Keep changes confined
to the requested repository and preserve the user's design decisions.
