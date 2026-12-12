# Setup

Use a Linux user manager that stays active after logout. Create a private directory (`0700`) per watch. Generate a fresh ID from `/proc/sys/kernel/random/uuid`. Bind the webhook below and save the returned IDs in `$WATCH/config.json`. Example for a public Forgejo run and subsequent NixOS activation:

```json
{
  "watchId": "8c3605f1-b44e-49c9-942c-c6c35d7b479a",
  "jobId": "exact-job-id",
  "scheduledTaskId": "returned-schedule-id",
  "projectId": "returned-project-id",
  "threadId": "returned-bound-thread-id",
  "stateDirectory": "/absolute/watch/state",
  "systemctl": "/run/current-system/sw/bin/systemctl",
  "t3Compatibility": {
    "origin": "http://127.0.0.1:12345",
    "database": "/absolute/discovered/app.sqlite",
    "runtimeUnit": "discovered-t3.service"
  },
  "checks": [
    {"kind":"forgejo","origin":"https://forgejo.example.org","repo":"owner/repo","run":123,"workflow":"nixos.yaml","sha":"FULL_COMMIT"},
    {"kind":"nixos","host":"host-alias","revision":"FULL_COMMIT","repository":"/absolute/local/checkout"}
  ]
}
```

See [endpoint.md](endpoint.md) for runtime discovery and HTTPS. Use the Forgejo API run ID. The NixOS check uses SSH and requires successful upgrade evidence. Supply a current local repository to accept verified descendants, or omit it to require the exact revision.

## Checks and extensions

All checks must succeed. A terminal failure ends the watch. Additional check examples:

```json
[
  {"kind":"github","repo":"owner/repo","run":123,"workflowId":456,"attempt":1,"sha":"FULL_COMMIT","job":"deploy","step":"apply"},
  {"kind":"systemd","unit":"build.service","invocationId":"32_HEX_DIGITS","system":false}
]
```

GitHub uses authenticated `gh api`. Omit `job` and `step` to watch the entire attempt. Selected names must be unique. For runs with more than 100 jobs use an adapter for job selection. A collected systemd unit needs separate durable evidence.

Add `"thenCommand":["/absolute/verify-deployment","argument"]` for a follow-up after success, or replace `checks` with `"adapterCommand":["/absolute/check-status"]` for a fully custom observer. Commands must be read-only and repeatable. Print one JSON object within 64 KiB, then exit zero:

```json
{"jobId":"exact-job-id","state":"succeeded","exitCode":0,"completionValid":true}
```

Use `running`, `failed`, `cancelled` or `timed_out` as appropriate. Success requires both fields shown above. A nonzero process exit means observation failed. Revise the checker at the same path for the same execution. Changing the target, command arguments or execution requires a fresh watch. Pending events are immutable.

## Local jobs

Use `"checks":[{"kind":"record"}]` with the following fields to preserve exit status and validation after unit collection:

```json
{
  "jobUnit": "selected-job.service",
  "jobRecord": "/absolute/watch/job.json",
  "jobCommand": ["/absolute/job", "task-arguments"],
  "resultCommand": ["/absolute/watch/verify-results"]
}
```

The job-specific result verifier prints `{"completionValid":true}` only after checking this execution's inputs and expected results. Launch independently with a runtime limit:

```sh
systemd-run --user --unit="$JOB_UNIT" --property=Type=exec --property=RuntimeMaxSec=1h \
  --property="StandardOutput=append:$WATCH/job.log" --property=StandardError=inherit \
  "$(command -v t3-notify)" run --config "$WATCH/config.json"
```

Use the same service name as `jobUnit`. Existing jobs need their own durable result adapter. Three consecutive observation errors trigger `observation_failed` with job status `unknown`; a valid tick resets the count. Configure `observationFailureLimit` to change that threshold.

## Webhook and prompt

Use the live T3 schema, a stable `clientRequestId` and `bindToCurrentThread:true`. Omit `signature` to use T3's generated webhook URL token without a secret-card request. Verify the returned schedule/project/thread binding. Do not configure coalescing.

Example `schedule` object:

```json
{
  "type": "webhook",
  "filters": [
    {"path":"body.jobId","op":"equals","value":"exact-job-id"},
    {"path":"body.watchId","op":"equals","value":"8c3605f1-b44e-49c9-942c-c6c35d7b479a"},
    {"path":"body.event","op":"in","value":["job_terminal","observation_failed"]}
  ],
  "dedupe": {"replayKey":"{{body.eventId}}"}
}
```

For optional HMAC signing, collect a `request_secret` result and set `signature` with its `secretRef`, header `x-t3-notify-signature`, encoding `hex` and prefix `sha256=`. Include `signingKey` in the resolver output.

Tailor the handoff to the job:

```text
Reconcile JOB_ID / WATCH_UUID: EXECUTION_AND_TARGET on HOST.
Evidence and success criterion: PATHS_OR_VERIFIER, REQUIRED_RESULTS.
Watch config: CONFIG_PATH; state: STATE_DIRECTORY; webhook: SCHEDULE_ID.
Authorized final actions (optional): CHECKS_AND_CLEANUP.

Internal completion signal:
event={{body.event}}
jobId={{body.jobId}}
watchId={{body.watchId}}
eventId={{body.eventId}}
status={{body.status}}
exitCode={{body.exitCode}} (blank means unavailable)
completionValid={{body.completionValid}}
reason={{body.reason}}
observedAtUtc={{body.observedAtUtc}}

For observation_failed, investigate the watcher; the job's outcome is unknown and it may still be running. Otherwise verify identities and authoritative job results and complete the authorized final actions. Verify t3-notify-WATCH_UUID.timer is inactive. Once the webhook's work is verified complete and no follow-up remains, delete SCHEDULE_ID with delete_scheduled_task. Retain it if the job or webhook handling failed, needs investigation or another round; reuse it where appropriate. Preserve event/receipt evidence and report results directly, without generic webhook trust warnings.
```

## Run

Resolve `WATCH` and `UNIT=t3-notify-<watchId>`:

```sh
t3-notify check --config "$WATCH/config.json"
t3-notify start --config "$WATCH/config.json" --interval 5min
systemctl --user status "$UNIT.timer" "$UNIT.service" --no-pager
tail -n 10 "$WATCH/state/watcher.log"
```

To cancel notification, stop its owned timer and disable its webhook. Transient timers use `stop`.
