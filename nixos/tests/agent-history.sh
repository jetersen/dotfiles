# shellcheck shell=bash
set -euo pipefail
[[ ${NIX_BUILD_TOP:-} == "$PWD" && $HOME == "$TMPDIR/home" ]] || exit 2
source_dir=$HOME/.t3/userdata
mkdir -p "$source_dir"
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
# Stub outbound metrics and Kopia in this sandbox.
cat >bin/curl <<SH
#!$BASH
if [[ \$* == *'/v1/metrics'* ]]; then echo "\$*" >> "$TMPDIR/metrics"; exit 0; fi
exit 1
SH
chmod +x bin/curl
export BACKUP_KOPIA_PASSWORD=test BACKUP_S3_ACCESS_KEY_ID=test BACKUP_S3_SECRET_ACCESS_KEY=test
export BACKUP_S3_BUCKET=test BACKUP_S3_ENDPOINT=test BACKUP_S3_REGION=test
echo "#!$BASH" >bin/kopia
cat >>bin/kopia <<'SH'
echo "$*" >> "$TMPDIR/kopia.log"
[[ $* != *maintenance* || -z ${FAIL:-} ]]
SH
chmod +x bin/kopia
root=$TMPDIR/agent-observability/backup
export BACKUP_ROOT=$root BACKUP_HOST=minisforum BACKUP_S3_PREFIX=agents/minisforum/
if FAIL=yes bash -euo pipefail backup; then exit 1; fi
test ! -e "$root/last-success"
bash -euo pipefail backup
grep -q -- '--prefix=agents/minisforum/' kopia.log
grep -q agent_backup_last_success metrics
grep -q '"stringValue":"minisforum"' metrics
test -s "$root/last-success"
test "$(sqlite3 "$root/t3/statev2.sqlite" 'select count(*) from orchestration_v2_projection_messages')" = 2
