# CI

Forgejo publishes the Flux OCI artifact and workload images, runs checks, and
deploys DNS and TrueNAS changes. See the
[iac workflows](https://forgejo.jetersen.dev/jetersen/iac/src/branch/main/.forgejo/workflows) for Flux and
[Homelab workflows](https://forgejo.jetersen.dev/jetersen/homelab/src/branch/main/.forgejo/workflows) for workload releases and infrastructure.

Jobs use Forgejo secrets or short-lived Authorized Integration tokens directly.
Varlock resolves credentials for local commands.

## Pull request checks

[PR checks](https://forgejo.jetersen.dev/jetersen/homelab/src/branch/main/.forgejo/workflows/pr-checks.yaml) selects checks using
[pr-checks.json](pr-checks.json). Its final `Required PR checks` job succeeds only
when every selected check succeeds and unrelated jobs are skipped. Branch protection
requires this aggregate status, which includes stateless Flux rendering and diffing
via `flate` whenever Kubernetes manifests change. The gate runs inline in the pool's
existing runner image without checking out the repository.

Edit check steps in their individual workflows, then run
`node .ci/generate-pr-checks.mjs` to update the ordinary PR jobs. JavaScript CI
rejects stale generated jobs. Keep path selection rules in sync when adding checks
or changing their scope; push and manual triggers stay in the individual workflows.

Forgejo requires `fast-forward-only` merges with other merge methods disabled
and branch protection blocking outdated PRs. Renovate regenerates stale branches
with its bot identity and re-arms native CI-gated automerge via the patched
worker adapter; see [Renovate](../infrastructure/renovate/README.md).

## Publication

The [iac Flux publisher](https://forgejo.jetersen.dev/jetersen/iac/src/branch/main/.forgejo/workflows/publish-oci.yaml) runs when packaged Kubernetes manifests or publication inputs
change, or on manual dispatch. Markdown files and unrelated infrastructure changes do not trigger publication.
Talos configuration, Python tests, bootstrap helpers, and the dashboard generator
are excluded too. Deployed scripts, dashboard JSON, and other workload assets
remain publication inputs. It validates manifests, retains `sha-<commit>` tags,
and advances `main` only while its publication inputs match the branch head. Remote Kustomize dependencies must be
bundled during publication so Flux can build without network access. Helm charts
and container images are fetched separately.

Workload images and the Flux OCI artifact publish only to Forgejo. Public
packages allow anonymous pulls from the LAN and tailnet; cold bootstrap recovery
can push the Flux artifact directly from a local checkout with
`flux push artifact`.

`backup-helper`, `renovate-operator`, `renovate-worker`, and `runner-job` have
independent SemVer releases. `git-cliff`
uses conventional commits affecting each component's selected inputs: `feat`
bumps minor, breaking changes bump major, and other changes bump patch.
[image-inputs.sh](image-inputs.sh) defines those inputs: backup-helper excludes
its Go tests, while runner-job includes the DNS compatibility tests. Keep workflow
path filters in sync with that script.

A `<component>/vX.Y.Z` Git tag reserves each release before building. Reruns reuse
it and preserve published image digests. Kubernetes pins versions and digests;
Renovate updates them. The `main` image tag advances only while component inputs
are still current.

After image publication, [image retention](image-retention.mjs) keeps the newest
three stable releases of each workload image, `main` and `keep-*` tags, and versions
under 30 days old. It protects version and digest pins in Kubernetes manifests and
running CI containers, including child manifests of retained OCI indexes.
Cleanup also reads the Rocket runner pin from `iac/main` and stops if its
digest is unavailable.
Publication refreshes its checkout before planning cleanup. Cleanup still refuses
stale checkouts and changing inventories. The native Forgejo Flux
cleanup rule remains separate. Retention runs after publication or a manual rerun
of the image publication workflow; it does not run on a daily timer.

Preview workload image retention locally with `npm exec -- varlock run -- node
.ci/image-retention.mjs`. Add `--apply` to delete eligible versions from a checkout
at `origin/main`. Rebuild deleted releases from their source tags when needed;
rebuilt digests may differ.

The [runner image](../infrastructure/forgejo/runner/Dockerfile) bundles build and
style tools, Flux, flate, and git-cliff. `setup-tool` reads versions from its
Dockerfile and uses upstream setup actions only when the bundled version differs.
This lets workflows run before a new runner image reaches both runners. Pulumi is
installed on demand by the TrueNAS workflow instead of bundled in the runner image.

Code-style workflows use the [CI worker pool](../kubernetes/apps/forgejo/ci/README.md).
They run the tools bundled in the published runner image, so changes that only bump
tool versions skip them; the runner image check builds and validates those. Branches
are checked through pull requests, and only `main` pushes run checks directly.
Docker builds run on Kubernetes. See the
[shared actions](actions/) and workflow path filters for checks and publication
triggers.

## Forgejo integrations

Configure Authorized Integrations in their respective repositories.

| Repository | Audience variable | Permission | Workflow |
| --- | --- | --- | --- |
| `iac` | `OCI_PACKAGES_AUDIENCE` | `write:package` | `publish-oci.yaml` |
| `homelab` | `OCI_PACKAGES_AUDIENCE` | `write:package` | `publish-images.yaml` |
| `homelab` | `IMAGE_RELEASE_AUDIENCE` | `write:repository` | `publish-images.yaml` |

Use separate integrations for the iac Flux publisher and the Homelab image
publisher. Restrict claims to the respective repository, `refs/heads/main`, the listed workflows, and
`push` or `workflow_dispatch` events. Request tokens with `actions/github-script`
and `core.getIDToken(audience)`, which also masks them in runner logs.

Renovate runs through the [operator](../infrastructure/renovate/README.md).
Repository configs extend `local>jetersen/homelab//.renovate/forgejo.json` for
[shared defaults](../.renovate/forgejo.json). Keep dependency-specific managers and
approval rules in each repository's `.forgejo/renovate.json` or its presets.
The [live compatibility gate](renovate-upgrade-policy.mjs) constrains Kubernetes
and Talos upgrades and checks upstream stable app releases before every worker run.

Homelab NuGet updates run [the solution lockfile restore](renovate-dotnet-locks.sh)
with the selected SDK and verified TrueNAS release package because Renovate's
built-in restore omits local package feeds. CI continues to restore in locked mode.

See [DNS setup](../infrastructure/dns/README.md) and
[TrueNAS setup](../infrastructure/truenas/README.md) for their deployment credentials.

## Flux webhook

Link the `jetersen/iac/flux` package to the `iac` repository and configure
a JSON webhook for package events. Use `flux-system/webhook-token`'s `token` as
the secret. The target is `https://webhook.jetersen.dev/flux` followed by the
`forgejo-oci-receiver` Receiver's `status.webhookPath`. Keep TLS verification
enabled and the hostname in Forgejo's webhook allowlist.

The [receiver](../kubernetes/cluster/flux-instance/app/forgejo-oci-receiver.yaml)
validates signatures and filters package events. Source polling remains the
fallback; Git push events can arrive before the artifact is published.

## Live upgrade policy

A missing Cilium patch entry can reuse a cached matrix only after fetching that
exact release's upstream document and verifying its SHA-256 matches the cached
document. Changed matrices and new minors still require a catalog refresh.

Renovate reads deployed versions from Kromgo and support matrices from the
[kubernetes-compatibility cache](https://forgejo.jetersen.dev/jetersen/kubernetes-compatibility).
The [policy generator](renovate-upgrade-policy.mjs) defines the version endpoint,
validation, and freshness limits. The runner needs LAN or tailnet access to that
endpoint. Missing, ambiguous, or stale inputs stop the workflow.

Kubernetes upgrades must satisfy the deployed Cilium, Envoy Gateway, Flux,
cert-manager, and Talos matrices. Talos minor upgrades must support the running
Kubernetes minor. Proposals cannot downgrade or skip a minor. Only patches on
the live minor auto-merge, subject to the
[release-age rules](../.renovate/autoMerge.json5); minor upgrades require dashboard
approval and manual merge. Do not override the generated version bounds or patch
automerge rules in repository presets.

## Local checks

```sh
node --test .ci/renovate-upgrade-policy.test.mjs .ci/setup-tool.test.mjs
node --test .ci/image-publishing.test.mjs .ci/image-retention.test.mjs
go -C infrastructure/backup/image test -race ./...
go -C infrastructure/backup/image vet ./...
```

Image publication tests need Git, git-cliff, Bash, and jq.

To inspect the live upgrade policy without changing the cluster or Renovate:

```sh
npm exec -- varlock run -- node .ci/renovate-upgrade-policy.mjs
```
