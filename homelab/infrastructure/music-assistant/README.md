# Music Assistant

The deployment uses the [private fork](https://forgejo.jetersen.dev/jetersen/music-assistant)
and its pinned image from the internal Forgejo registry. Build and upstream-sync
procedures live in the fork's `FORK.md` and `Dockerfile.private`.

The [deployment](../../kubernetes/apps/music-assistant/app/deployment.yaml) and
[storage claims](../../kubernetes/apps/music-assistant/app/storage.yaml) define
the runtime configuration and persistent storage.

Renovate tracks stable server releases in the fork's `UPSTREAM_CANDIDATE`.
The proposal triggers a disposable rebase and private image checks. Leave the
proposal unmerged. Resolve any conflicts in a reviewed fork update, run the full
fork tests and advance the candidate with `FORK_BASE`. Only the fork's main
publication workflow should push the tested image. The [homelab Renovate
rule](../../.forgejo/renovate.json) accepts published private CI tags and pins
their digest. An upstream release alone cannot supply a deployment tag.
