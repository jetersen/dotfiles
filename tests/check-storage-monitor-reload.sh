#!/usr/bin/env bash
# Run on Framework with OLD_PLUGIN NEW_PLUGIN DUX_ROOT [--actions-available].
# Check Qt's cache across a plugin upgrade without performing disk actions.
set -euo pipefail
old=$(realpath "$1")
NEW_SOURCE=$(realpath "$2")
dux=$(realpath "$3")
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
for dir in "$dux"/*/; do ln -s "$dir" "$root/"; done
export NEW_SOURCE LINK_PATH=$root/plugin RESULT_PATH=$root/result PLUGIN_URL=file://$root/plugin
NEW_COMPONENT=$(jq -er '.component | ltrimstr("./")' "$NEW_SOURCE/plugin.json")
export NEW_COMPONENT EXPECT_ACTIONS=0
if [[ ${4:-} == --actions-available ]]; then EXPECT_ACTIONS=1; fi
ln -s "$old" "$LINK_PATH"
cp "$(dirname "$0")/storage-reload.qml" "$root/shell.qml"
status=0
QT_QPA_PLATFORM=wayland timeout 35 quickshell --path "$root/shell.qml" --no-color >"$root/log" 2>&1 || status=$?
if [[ -s $RESULT_PATH ]]; then cat "$RESULT_PATH"; else tail -c 6000 "$root/log"; exit 1; fi
exit "$status"
