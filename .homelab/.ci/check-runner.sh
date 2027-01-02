#!/usr/bin/env bash
set -euo pipefail
source /etc/os-release
test "$VERSION_CODENAME" = trixie
node --version
git --version
docker --version
podman-remote --version
skopeo --version
kubectl version --client
curl --version
jq --version
python3 --version
dnscontrol version
go version
ruff --version
biome --version
gcc --version
flux --version
flate --version
git-cliff --version
nix --version
test "$(nix --extra-experimental-features nix-command config show build-users-group)" = nixbld
test -n "$(getent group nixbld | cut -d: -f4)"
