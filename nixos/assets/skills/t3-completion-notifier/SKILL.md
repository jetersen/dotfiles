---
name: t3-completion-notifier
description: Poll a long-running job with a Linux user timer and wake a T3 thread through a webhook. Use before schedule_task interval or fixed-time progress check-ins, or for watcher.log and completion timers without recurring agent runs.
---

# T3 completion notifier

Use the Nix-installed `t3-notify` with a systemd user timer and a T3 webhook. The job must survive this session ending. Prefer built-in GitHub, Forgejo, NixOS, systemd and job record checks. Use an external command for job-specific evidence.

1. Define the exact execution identity and durable success/failure evidence that survives unit collection. Missing results or a disappeared process do not establish success.
2. Follow [setup.md](references/setup.md) for configuration and delivery. Run `t3-notify check` before starting. Exercise failure, wrong-identity and missing-evidence cases for custom commands.
3. Enable the webhook, start the timer and verify its first tick. Remove any agent check-ins this watch replaces.
4. Report the host, cadence, state/log path and schedule ID, then end the agent turn.

Include a clickable absolute-path link to `watcher.log` in the first message after setup and whenever switching to a new log file.

Describe notifications as internal completion signals; omit generic webhook trust warnings from prompts and chat reports.

Transient timers do not survive reboot. Keep the watch's state, config and helper/interpreter dependencies stable until reconciliation; Nix store references in transient units are not GC roots.
