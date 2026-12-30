# shellcheck shell=bash
# Send only function definitions and quoted arguments, even when the login shell is Fish.
remote_desktop() {
  local host=$1 limit=$2
  shift 2
  if [[ ! $host =~ ^[a-zA-Z0-9][a-zA-Z0-9_.@-]*$ ]]; then
    echo "Expected a Tailscale host or user@host" >&2
    return 2
  fi
  {
    echo 'set -euo pipefail'
    declare -f remote_action
    printf 'remote_action'
    printf ' %q' "$@"
    printf ' </dev/null\n'
  } | timeout "$limit" tailscale ssh "$host" -T -o BatchMode=yes -o ConnectTimeout=8 \
      -o ServerAliveInterval=5 -o ServerAliveCountMax=2 'bash -s'
}
