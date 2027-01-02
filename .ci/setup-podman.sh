#!/usr/bin/env bash
set -euo pipefail

# Bootstrap older job images, including the one building its replacement.
if ! command -v podman-remote >/dev/null; then
  apt-get update
  apt-get install -y --no-install-recommends podman-remote
fi
# Forgejo mounts Rocket's rootless Podman service at the Docker socket path.
export CONTAINER_HOST=unix:///var/run/docker.sock
podman-remote version
echo "CONTAINER_HOST=$CONTAINER_HOST" >> "${GITHUB_ENV:?}"

# Debian's client forwards its local profile filename to the NixOS server.
# Keep the client copy out of discovery so the server uses its built-in filter.
profile=/usr/share/containers/seccomp.json
if [[ -f $profile ]]; then
  mv "$profile" "$profile.client"
fi
