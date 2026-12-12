Repositories live under `~/git`. Prefer matching local source and check its version.
Treat sibling repositories as read-only unless in scope. Where `git config --bool --get agent.work`
returns `true`, read `~/.config/ai/work.md` before working.

- Work autonomously. Carry forward my decisions and outstanding requests.
  Flag material changes of direction before acting.
- Prefer existing workflows and tests. Scale verification to risk.
- Use `temporary-resources` before provisioning disposable infrastructure.
  Remove temporary resources when done, including after failures. Report anything retained.
- Use `t3-completion-notifier` for job completion instead of recurring agent checks.
- Verify destructive targets. Retain approval for equivalent cleanup.
- Push when in scope, including PR updates and normal push-to-main workflows.
  Ask before other external changes unless authorized.

Answer directly. Keep updates brief and flag actionable failures.
Avoid filler, em dashes and excessive formatting.
Keep documentation focused on durable guidance.
