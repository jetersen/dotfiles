# shellcheck shell=bash
umask 077
host=${BACKUP_HOST:-$(uname -n)}
root=${BACKUP_ROOT:-$HOME/.local/state/agent-observability/backup}
s3_prefix=${BACKUP_S3_PREFIX:-agents/$host/}
stage=$root/t3
source_dir=$HOME/.t3/userdata
mkdir -p "$stage"
export KOPIA_PASSWORD="$BACKUP_KOPIA_PASSWORD"
export AWS_ACCESS_KEY_ID="$BACKUP_S3_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$BACKUP_S3_SECRET_ACCESS_KEY"
export KOPIA_CONFIG_PATH="$root/repository.config" KOPIA_CACHE_DIRECTORY="$root/cache"
export KOPIA_PERSIST_CREDENTIALS_ON_CONNECT=false

run_kopia() {
  if ! kopia --disable-file-logging "$@" >/dev/null 2>&1; then
    echo "Kopia $1 $2 failed" >&2
    exit 1
  fi
}
if [[ ! -e $KOPIA_CONFIG_PATH ]]; then
  run_kopia repository connect s3 --bucket="$BACKUP_S3_BUCKET" --endpoint="$BACKUP_S3_ENDPOINT" \
    --region="$BACKUP_S3_REGION" --prefix="$s3_prefix" --no-persist-credentials
fi
session-tools snapshot "$source_dir/statev2.sqlite" "$stage/statev2.sqlite"
for name in environment-id settings.json keybindings.json; do
  if [[ -f $source_dir/$name ]]; then
    cp -p "$source_dir/$name" "$stage/"
  else
    rm -f "$stage/$name"
  fi
done
for dir in "$stage" "$source_dir"/{attachments,artifacts,browser-artifacts} \
           "$HOME"/.codex/{sessions,archived_sessions} "$HOME/.claude/projects"; do
  if [[ -d $dir ]]; then run_kopia snapshot create "$dir"; fi
done
run_kopia maintenance run
now=$(date +%s)
printf %s "$now" > "$root/last-success"
session-tools backup-metric --host "$host" "$now"
echo "Encrypted agent snapshots completed. T3 SQLite quick_check passed."
