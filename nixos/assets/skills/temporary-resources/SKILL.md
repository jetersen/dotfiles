---
name: temporary-resources
description: Use before creating disposable test or diagnostic infrastructure, when retrying or handing off experiments, and when cleaning up agent-created resources.
---

# Temporary resources

Before provisioning, check for reusable capacity. Identify the owner, environment,
baseline and removal method. Prefer automatic expiry. Tag temporary resources
with the task and expiry where supported.

Record exact IDs and dependencies as they are created in durable task state
outside the repository. Include retries and pass the inventory to whoever
continues the task. Arrange cleanup that survives a failed or interrupted run.

For local experiments, include model downloads, build outputs, Docker
volumes and copies of test projects. Keep results separate from disposable
files. Measure large directories with `workstation-tools storage PATH...`.

Remove disposable resources as soon as their purpose ends. For earlier sessions,
match creation records to live ownership and usage. Check for traffic, shared
dependencies, retained data and rollback needs. Honor explicit retention,
stop-only requests and applicable approval rules. Ask if ownership or scope is unclear.

Undo temporary capacity and configuration through the owning controller.
Terminate standalone test instances and check for retained disks, addresses,
permissions and timers. Stopping an instance leaves its storage allocated.

Recheck the inventory against live state. For anything left, give its name,
ID, location, reason and cleanup plan.
