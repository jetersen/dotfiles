#!/usr/bin/env bash
set -euo pipefail

component=${1:?Expected image component}
source "$(dirname "${BASH_SOURCE[0]}")/image-inputs.sh" "$component"
prefix=${component^^}
prefix=${prefix//-/_}
version_var=${prefix}_VERSION
revision_var=${prefix}_REVISION
epoch_var=${prefix}_EPOCH
version=${!version_var:?}
revision=${!revision_var:?}
epoch=${!epoch_var:?}
image="${REGISTRY:?}/${REPOSITORY,,}/$component"
release="$image:$version"
directory=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/image-publish.XXXXXX")
trap 'rm -rf -- "$directory"' EXIT

verify_release_labels() {
  if ! jq -e --arg revision "$revision" --arg version "$version" \
    '.config.Labels["org.opencontainers.image.revision"] == $revision and
     .config.Labels["org.opencontainers.image.version"] == $version' "$directory/config" > /dev/null; then
    echo "Refusing to publish or replace $release: its revision or version label does not match this release." >&2
    exit 1
  fi
}

# Do this before building: a published release is immutable, including on reruns
# and on a different runner with a different build cache.
if skopeo inspect --config "docker://$release" \
    > "$directory/config" 2> "$directory/error"; then
  verify_release_labels
  echo "Reusing $release; skipping build and release push."
elif grep -Eqi 'manifest unknown|MANIFEST_UNKNOWN|no such manifest' "$directory/error"; then
  podman-remote build --format oci --ignorefile "$dockerfile.dockerignore" -f "$dockerfile" --build-arg REVISION="$revision" \
    --build-arg VERSION="$version" --build-arg SOURCE_DATE_EPOCH="$epoch" \
    -t "$release" .
  podman-remote image inspect "$release" --format '{{json .}}' > "$directory/local-config"
  # Podman's local inspection uses Config; registry inspection uses config.
  jq '{config: .Config}' "$directory/local-config" > "$directory/config"
  verify_release_labels
  if [ "$component" = backup-helper ]; then
    podman-remote run --pull=never --rm --network none --read-only --user 1000:1000 \
      --cap-drop ALL --security-opt no-new-privileges "$release" --help
  elif [ "$component" = renovate-operator ]; then
    podman-remote run --pull=never --rm --network none --read-only --cap-drop ALL \
      --security-opt no-new-privileges "$release" --help
  elif [ "$component" = renovate-worker ]; then
    podman-remote run --pull=never --rm --network none --cap-drop ALL --security-opt no-new-privileges \
      --entrypoint bash "$release" -c 'node --check /opt/renovate/config.cjs && nix --version && python3 --version && command -v install-tool'
    podman-remote run --pull=never --rm -i --network none --cap-drop ALL --security-opt no-new-privileges \
      --entrypoint bash \
      -e RENOVATE_SOURCE_PATH=/usr/local/renovate \
      -e RENOVATE_POLICY_PATH=/opt/renovate/renovate-upgrade-policy.mjs \
      "$release" -c '
        cat > /tmp/upgrade-policy.integration.test.mjs
        exec /usr/local/renovate/node --test /tmp/upgrade-policy.integration.test.mjs
      ' < infrastructure/renovate/worker/upgrade-policy.integration.test.mjs
  else
    podman-remote run --pull=never --rm -i --network none --read-only --cap-drop ALL \
      --security-opt no-new-privileges "$release" \
      bash -s < .ci/check-runner.sh
  fi
  podman-remote save --format oci-archive --output "$directory/image.tar" "$release"
  skopeo copy --format oci "oci-archive:$directory/image.tar" "docker://$release"
  skopeo inspect --raw "docker://$release" |
    jq -e '.mediaType == "application/vnd.oci.image.manifest.v1+json"' > /dev/null
else
  cat "$directory/error" >&2
  exit 1
fi

git fetch --no-tags origin refs/heads/main
if [ -n "$(git diff --name-only HEAD FETCH_HEAD -- "${paths[@]}")" ]; then
  echo "Newer $component inputs exist; leaving main unchanged."
  exit 0
fi
digest=$(skopeo inspect --no-tags --format '{{.Digest}}' "docker://$release")
if skopeo inspect --no-tags --format '{{.Digest}}' "docker://$image:main" \
    > "$directory/main-digest" 2> "$directory/error"; then
  if [ "$(cat "$directory/main-digest")" = "$digest" ]; then
    echo "$image:main already points to $version."
    exit 0
  fi
elif ! grep -Eqi 'manifest unknown|MANIFEST_UNKNOWN|no such manifest' "$directory/error"; then
  cat "$directory/error" >&2
  exit 1
fi
skopeo copy --preserve-digests "docker://$image@$digest" "docker://$image:main"
test "$(skopeo inspect --no-tags --format '{{.Digest}}' "docker://$image:main")" = "$digest"
