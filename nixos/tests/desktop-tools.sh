# shellcheck shell=bash
set -euo pipefail
[[ ${NIX_BUILD_TOP:-} == "$PWD" && $HOME == "$TMPDIR/home" ]] || exit 2
audio=$2
echo '{"ship_it":"🚢🚀","clap":"👏🎉","flight":"✈"}' > custom
echo '[{"emoji":"👏","aliases":["clap"]},{"emoji":"✈️","aliases":["airplane"]}]' |
  jq --slurpfile custom custom -f "$1" |
  jq -e '.byEmoji["✈"] == ["airplane","flight"] and ([.customEntries[].emoji] | sort) == (["👏🎉","✈","🚢🚀"] | sort)'
for invalid in '{":bad:":"🙂"}' '{"bad":" "}'; do
  echo "$invalid" >custom
  if echo '[]' | jq --slurpfile custom custom -f "$1"; then exit 1; fi
done

mock() { { echo "#!$BASH"; echo 'set -eu'; cat; } > "bin/$1"; chmod +x "bin/$1"; }
mock wpctl <<'SH'
echo "$*" >>calls
case $1 in
  inspect) echo "id $(cat sink), test" ;;
  set-volume) echo "${NEXT:-42}" >sink ;;
  get-volume) echo 'Volume: 0.20' ;;
esac
SH
echo 42 >sink
bash -euo pipefail "$audio" limit-unmute 25
grep -v '^inspect' calls | cmp - <(printf '%s\n' 'set-volume --limit 0.250000 42 0%+' 'set-mute 42 0' 'get-volume 42')
if NEXT=43 bash -euo pipefail "$audio" set 33; then exit 1; fi
if bash -euo pipefail "$audio" limit 101; then exit 1; fi

mock playerctl <<'SH'
case $* in
  --list-all) printf 'music\nidle\n' ;;
  '--player=idle status') echo Paused ;;
  '--player=music status') cat state ;;
  '--player=music pause') echo Paused >state ;;
  '--player=music play') echo Playing >state ;;
  *) touch unexpected; exit 1 ;;
esac
SH
mock notify-send <<'SH'
echo "$*" >>notifications
SH
mock rec <<'SH'
wav=$8
shift 8
case ${MODE:-} in
  cancel) touch "$wav"; exec sleep 15 ;;
  finish) cp speech.wav "$wav"; exec env --default-signal=INT sleep 15 ;;
  bad) echo 'invalid' >"$wav" ;;
  *) sox speech.wav "$wav" "$@" ;;
esac
SH
mock whisper-cli <<'SH'
[[ ${MODE:-} != fail ]]
soxi -s "$4" >samples
printf '  transcript  \n' >"${!#}.txt"
SH
mock wtype <<'SH'
echo "$*" >typed
SH
echo Playing >state
sox -n -r 16000 -b 16 -c 1 speech.wav synth 1 sine 440 vol 0.02 pad 0 4
session-tools dictate model
test "$(cat typed)" = '-- transcript'
test "$(cat samples)" -ge 15000
test "$(cat samples)" -lt 20000
rm typed
for mode in bad fail; do
  if MODE=$mode session-tools dictate model; then exit 1; fi
  test "$(cat state)" = Playing
done
for mode in cancel finish; do
  : >notifications
  MODE=$mode session-tools dictate model &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || true' EXIT
  for _ in {1..100}; do if grep -q Listening notifications; then break; fi; sleep .02; done
  grep -q Listening notifications
  if [[ $mode == cancel ]]; then kill -TERM "$pid"; else kill -INT "$pid"; fi
  wait "$pid"
  trap - EXIT
  test "$(cat state)" = Playing
  test ! -e unexpected
  if [[ $mode == cancel ]]; then test ! -e typed; else test -s typed; fi
  if compgen -G "$XDG_RUNTIME_DIR/dictation-*"; then exit 1; fi
done
