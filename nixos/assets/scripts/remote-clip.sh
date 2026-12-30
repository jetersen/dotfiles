# shellcheck shell=bash
remote_action() {
  # Both desktops install wl-paste with the session recovery wrapper.
  local types mime='' candidate preferred
  types=$(timeout 5 wl-paste --list-types)
  if [[ $1 != text ]]; then
    while IFS= read -r candidate; do
      if [[ $candidate == image/png ]]; then mime=$candidate; break; fi
      if [[ -z $mime && $candidate == image/* ]]; then mime=$candidate; fi
    done <<< "$types"
  fi
  if [[ -z $mime && $1 != image ]]; then
    for preferred in 'text/plain;charset=utf-8' text/plain utf8_string; do
      while IFS= read -r candidate; do
        if [[ ${candidate,,} == "$preferred" ]]; then mime=$candidate; break 2; fi
      done <<< "$types"
    done
  fi
  if [[ -z $mime ]]; then echo "No supported clipboard content for $1" >&2; return 1; fi
  printf '%s\n' "$mime"
  timeout 10 wl-paste --no-newline --type "$mime"
}

umask 077
host='' output='' kind=auto copy=yes
while (($#)); do
  case $1 in
    --type) kind=$2; shift ;;
    -o|--output) output=$2; shift ;;
    --no-copy) copy=no ;;
    --help|-h) echo "remote-clip HOST [--type auto|image|text] [-o FILE|DIR|-] [--no-copy]"; exit ;;
    -*) exit 2 ;;
    *) [[ -z $host ]]; host=$1 ;;
  esac
  shift
done
[[ $kind =~ ^(auto|image|text)$ ]]
base=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}
work=$(mktemp -d "$base/remote-clip.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
remote_desktop "$host" 30 "$kind" > "$work/data"
{
  IFS= read -r mime
  cat > "$work/body"
} < "$work/data"
case ${mime,,} in
  utf8_string) mime='text/plain;charset=utf-8'; ext=txt ;;
  text/plain|'text/plain;charset=utf-8') mime=${mime,,}; ext=txt ;;
  image/*)
    [[ $mime =~ ^image/[a-zA-Z0-9.+-]+$ && -s $work/body ]]
    ext=${mime#image/}
    case $ext in jpeg) ext=jpg ;; svg+xml) ext=svg ;; esac ;;
  *) echo "Unsupported clipboard response" >&2; exit 1 ;;
esac
if [[ $output == - ]]; then cat "$work/body"; exit; fi
if [[ -z $output ]]; then output=$base/; fi
if [[ -d $output || $output == */ ]]; then
  mkdir -p -- "$output"
  output=$(mktemp -- "$output/remote-clip-XXXXXXXX.$ext")
fi
dir=$(dirname -- "$output")
mkdir -p -- "$dir"
temp=$(mktemp -- "$dir/.remote-clip-XXXXXXXX")
trap 'rm -rf -- "$work"; rm -f -- "$temp"' EXIT
cat "$work/body" > "$temp"
mv -T -- "$temp" "$output"
if [[ $copy == yes ]] && ! timeout 10 wl-copy --type "$mime" < "$output" >/dev/null; then
  echo "Saved $output but local copy failed" >&2
fi
printf '%s\n' "$output"
