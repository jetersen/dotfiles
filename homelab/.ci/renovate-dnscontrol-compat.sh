#!/usr/bin/env bash
set -euo pipefail

# Go ignores replace directives in dependency modules. Keep compat/go.mod's
# replaces and miekg/dns version aligned with DNSControl when Renovate upgrades it.
go_version=$(awk '$1 == "go" { print $2 }' infrastructure/dns/compat/go.mod)
[[ $go_version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
if [ "$(go env GOVERSION 2>/dev/null || true)" != "go$go_version" ]; then
  # install-tool is provided by the pinned Renovate container (Containerbase).
  install-tool golang "$go_version"
fi
python3 infrastructure/dns/sync-compat-deps.py
