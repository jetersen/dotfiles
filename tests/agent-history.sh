set -euo pipefail
[[ ${NIX_BUILD_TOP:-} == "$PWD" && $HOME == "$TMPDIR/home" ]] || exit 2
export AGENTSVIEW_DATA_DIR=$HOME/search
source_dir=$HOME/.t3/userdata
mkdir -p "$source_dir" "$AGENTSVIEW_DATA_DIR"
echo sandbox > "$source_dir/environment-id"
db=$source_dir/statev2.sqlite
sqlite3 "$db" <<'SQL'
CREATE TABLE projection_projects(id);
CREATE TABLE orchestration_v2_projection_threads(thread_id, updated_at, deleted_at, payload_json);
CREATE TABLE orchestration_v2_projection_messages(thread_id, message_id, created_at, updated_at, payload_json);
INSERT INTO orchestration_v2_projection_threads VALUES
 ('test','2024',NULL,'{"id":"test","title":"Sample","createdAt":"2024-01-01T00:00:00Z","updatedAt":"2024-01-01T00:00:10Z"}');
INSERT INTO orchestration_v2_projection_messages VALUES
 ('test','a','1','2024','{"role":"user","id":"a","text":"hello","createdAt":"2024-01-01T00:00:00Z"}'),
 ('test','b','2','2024','{"role":"assistant","id":"b","text":"world","createdAt":"2024-01-01T00:00:10Z"}');
SQL
# Exercise the real AgentsView API. Stub outbound metrics and Kopia in this sandbox.
agentsview serve --no-sync --no-browser --no-update-check --base-path /sessions --port 8120 > server.log 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true; wait "$server" || true' EXIT
real=$(command -v curl)
cat >bin/curl <<SH
#!$BASH
if [[ \$* == *'/v1/metrics'* ]]; then echo "\$*" >> "$TMPDIR/metrics"; exit 0; fi
exec "$real" "\$@"
SH
chmod +x bin/curl
timeout 15 session-tools index || { tail server.log; exit 1; }
test -s "$AGENTSVIEW_DATA_DIR/t3-import-cursor"
curl -fsS http://127.0.0.1:8120/sessions/api/v1/sessions/chatgpt:t3-test | jq -e '.message_count == 2 and (.first_message | contains("t3-thread://v2/sandbox/test"))'
# Streaming threads wait for the next edit, which can arrive on the message alone.
sqlite3 "$db" "UPDATE orchestration_v2_projection_messages SET updated_at='9998',
  payload_json=json_set(payload_json,'$.text','edited','$.streaming',json('true')) WHERE message_id='a'"
timeout 15 session-tools index | grep 'Imported 0 conversations'
sqlite3 "$db" "UPDATE orchestration_v2_projection_messages SET updated_at='9999',
  payload_json=json_set(payload_json,'$.streaming',json('false')) WHERE message_id='a'"
timeout 15 session-tools index | grep 'Imported 1 conversations'
curl -fsS http://127.0.0.1:8120/sessions/api/v1/sessions/chatgpt:t3-test | jq -e '.first_message | endswith("edited")'
grep -q agent_t3_threads_total metrics
export BACKUP_KOPIA_PASSWORD=test BACKUP_S3_ACCESS_KEY_ID=test BACKUP_S3_SECRET_ACCESS_KEY=test
export BACKUP_S3_BUCKET=test BACKUP_S3_ENDPOINT=test BACKUP_S3_REGION=test
echo "#!$BASH" >bin/kopia
cat >>bin/kopia <<'SH'
echo "$*" >> "$TMPDIR/kopia.log"
[[ $* != *maintenance* || -z ${FAIL:-} ]]
SH
chmod +x bin/kopia
root=$TMPDIR/agent-observability/backup
if FAIL=yes bash -euo pipefail backup; then exit 1; fi
test ! -e "$root/last-success"
bash -euo pipefail backup
grep -q -- '--prefix=agents/rocket/' kopia.log
grep -q agent_backup_last_success metrics
test -s "$root/last-success"
test "$(sqlite3 "$root/t3/statev2.sqlite" 'select count(*) from orchestration_v2_projection_messages')" = 2
