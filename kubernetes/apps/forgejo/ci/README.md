# Forgejo CI workers

Use `linux-docker` for jobs that run on either pool. Rocket runs the same OCI
image with rootless Podman. Use `runner-rocket` for image builds and
[connect Podman](../../../../.ci/setup-podman.sh) to the mounted runner socket.
Use `[linux-docker, runner-kubernetes]` when a job needs the shared Docker
backend or cluster network access.
The [ScaledJob](scaledjob.yaml)
and [iac ScaledJob](dotfiles-scaledjob.yaml) define polling, concurrency,
job lifetime, and rollout behavior;
[runner.yaml](runner.yaml) and [dotfiles-runner.yaml](dotfiles-runner.yaml) define
the executors.

Use `dotfiles-nix` for NixOS builds in `jetersen/iac`. The dedicated Rocket runner executes
jobs inside a NixOS container. The Kubernetes fallback uses a privileged Docker
job for the Nix sandbox. Keep the workflow serialized because fallback jobs
share a writable Nix store. Restrict both executors to trusted workflows.

The iac workers wait five seconds before claiming a job so the persistent Rocket
runner gets the first opportunity. This is a preference, not strict runner
priority; Kubernetes can claim an unclaimed job after the delay. Kubernetes-only
iac checks also incur the delay.

Keep each KEDA label query in sync with its runner configuration. Forgejo returns a
waiting job when every label requested by the job is present in the query, so this
matches both ordinary `linux-docker` jobs and jobs requiring the Kubernetes label.

Each repository uses its own persistent runner registration shared by its
one-job processes. Keep registration and the scaler's read-only repository API
token in the SOPS-encrypted Secret. Only runner credentials are mounted in
workers. The scaler credential stays with KEDA.

Workers connect to a shared [Docker backend](docker-backend.yaml), which retains
image layers on a persistent PVC. Only worker pods can reach its Docker API. The backend has no runner registration, Kubernetes token, host
socket, or node containerd socket mounted. Its privileged daemon has a configured
memory limit; CPU quotas remain omitted.

Size the backend's aggregate memory ceiling to leave headroom for cluster
services, including when both worker pools are busy. Nested builds count toward
that ceiling. Runner capacity is per worker; use each ScaledJob's replica limit
to control the number of simultaneous jobs.

This pool is for trusted repository workflows. Jobs share a Docker engine and can
inspect or control each other's CI containers. They retain separate job networks
and workspaces, but the shared engine is not an isolation boundary between jobs.
Nested containers use cluster DNS; `docker` resolves to their daemon gateway.
Docker allocates /24 networks inside 172.28.0.0/16 to avoid the Kubernetes pod
and service ranges.
The backend network policy preserves access to the same registries and deployment
endpoints used by the workers.

The PVC survives backend pod replacement. Never mount its Docker data directory
into multiple daemons. [Startup](docker-entrypoint.sh) removes stale stopped
containers, networks, and job volumes before becoming ready, while retaining image
layers and volumes labelled `ci.persistent=true`. Cache budgets are defined in the
backend configuration; startup and periodic cleanup are defined in the entrypoint.
Unused images older than a day are pruned when free space falls below 25%.
The entrypoint also trims the Docker filesystem at startup, hourly, and after pruning so deleted
blocks return to the thin pool. Monitor PVC and thin-pool capacity.
Resize the existing backend claim in [docker-storage.yaml](docker-storage.yaml);
the StatefulSet claim template supplies only the initial size and is immutable.

The backend uses `OnDelete` updates to avoid restarting the shared engine during
CI. For an engine or configuration update, pause KEDA, let active Kubernetes jobs
finish, then replace the backend pod and verify it is ready before unpausing KEDA.
The PVC and image cache remain. Never restart it while CI jobs are active. Ordinary
job-image updates need no backend restart; the daemon pulls the new pinned image
and retains reusable layers. Clearing Docker storage requires stopping the pool
and explicit approval. A cache miss or cleanup can still require a cold pull.

Keep `dotfiles-nix-cache` mounted at `/nix` on Kubernetes. The fallback
image must provide a bootstrap Nix binary outside the mounted store. Keep
credentials in disposable job storage. Rocket uses the host Nix daemon.

The KEDA release is reconciled before this pool. To stop new workers while
allowing active jobs to finish, set `autoscaling.keda.sh/paused: "true"` on the
ScaledJob through GitOps.
