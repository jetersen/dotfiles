# shellcheck shell=bash
set -euo pipefail

# Build a stubbed copy of antigravity-wrapper.sh that echoes argv instead of launching agy.
stub="$TMPDIR/agy-stub"
printf '#!%s\n' "$(command -v bash)" >"$stub"
cat >>"$stub" <<'SH'
printf '%s\n' "$@" > "$TMPDIR/agy-args"
SH
chmod +x "$stub"

store_dir="$TMPDIR/fake-store"
mkdir -p "$store_dir"

wrapper="$TMPDIR/agy-wrapper"
sed \
  -e "s|@runtimeShell@|$(command -v bash)|g" \
  -e "s|@agy@|$stub|g" \
  -e "s|@jq@|$(command -v jq)|g" \
  -e "s|@coreutils@|$(dirname "$(dirname "$(command -v readlink)")")|g" \
  -e "s|@storeDir@|$store_dir|g" \
  "$1" >"$wrapper"
chmod +x "$wrapper"

# 1. Standalone invocation updates ~/.gemini/antigravity-cli/settings.json and preserves auth.
ln -s "$TMPDIR/nonexistent-profile" "$HOME/.nix-profile"
mkdir -p "$HOME/.gemini/antigravity-cli"
printf '{"auth":{"type":"oauth-personal"},"permissions":{"allow":["read_file(/custom)"]}}\n' \
  >"$HOME/.gemini/antigravity-cli/settings.json"
"$wrapper" --version
jq -e --arg r "read_file($store_dir)" --arg p "read_file($HOME/.nix-profile)" '
  .auth.type == "oauth-personal"
  and (.permissions.allow | index("read_file(/custom)") != null)
  and (.permissions.allow | index($r) != null)
  and (.permissions.allow | index($p) != null)
' "$HOME/.gemini/antigravity-cli/settings.json" >/dev/null
test "$(cat "$TMPDIR/agy-args")" = "--version"

# Idempotent second run does not rewrite the file.
inode_before=$(stat -c %i "$HOME/.gemini/antigravity-cli/settings.json")
"$wrapper" --version
inode_after=$(stat -c %i "$HOME/.gemini/antigravity-cli/settings.json")
test "$inode_before" = "$inode_after"

# 2. T3 Code ACP invocation with custom --gemini-dir and --app-data-dir patches that exact settings.json.
t3_dir="$HOME/.t3/userdata/providers/antigravity/abc123"
mkdir -p "$t3_dir/antigravity-acp"
printf '{"auth":{"type":"oauth-personal"}}\n' >"$t3_dir/antigravity-acp/settings.json"
"$wrapper" acp --gemini-dir "$t3_dir" --app-data-dir antigravity-acp --stdio
jq -e --arg r "read_file($store_dir)" '
  .auth.type == "oauth-personal"
  and (.permissions.allow | index($r) != null)
' "$t3_dir/antigravity-acp/settings.json" >/dev/null

# 3. Read-only settings.json is skipped cleanly without blocking launch.
ro_dir="$TMPDIR/ro-gemini"
mkdir -p "$ro_dir/antigravity-cli"
printf '{"auth":{"type":"oauth-personal"}}\n' >"$ro_dir/antigravity-cli/settings.json"
chmod 400 "$ro_dir/antigravity-cli/settings.json"
"$wrapper" --gemini-dir="$ro_dir" --stdio
jq -e '.permissions == null' "$ro_dir/antigravity-cli/settings.json" >/dev/null
chmod 600 "$ro_dir/antigravity-cli/settings.json"
