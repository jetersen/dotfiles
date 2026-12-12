---
name: blast-radius
description: Assess what a change could break beyond its diff, including downstream callers, deployed infrastructure and rollback compatibility.
---

# Blast radius

Start from the intended behavior and actual target. Identify the one or two
assumptions that determine whether the change is safe.

Trace affected consumers beyond symbol references. Check pinned versions,
generated clients, serialized data, shared infrastructure and deployed
configuration where relevant. Include mixed versions and rollback only when
those paths can occur. Distinguish observed use from hypothetical dependencies.

Test the decisive assumptions with the cheapest reliable evidence available.
Prefer existing checks, previews, traces or a focused reproduction against the
matching version. Respect the scope of a read-only review. Do not trigger a
rollout, provision resources or run destructive probes just to prove a risk.

Report who is affected, likelihood, severity and evidence. Consider operating
hours and accepted interruptions. A brief restart can be harmless while a rare
data-loss path can block release. Separate confirmed risks from cleared concerns
and unresolved assumptions. Recommend the smallest useful mitigation or check.
