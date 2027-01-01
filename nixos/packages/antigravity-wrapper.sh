#!@runtimeShell@
# shellcheck shell=bash
# Launcher for Antigravity CLI on NixOS.
#
# Antigravity's Linux terminal sandbox (exebox/sbox) mounts only FHS system
# directories plus paths allowed via read_file(...)/write_file(...) rules.
# Without read-only rules for the Nix store and profile symlinks, sbox cannot
# resolve agy's ELF interpreter or any NixOS binary on PATH and fails with:
#   sbox: exec /proc/self/exe: no such file or directory
#
# Ensure those read_file(...) rules exist in the target settings.json before
# launching agy — supporting both standalone `agy` (~/.gemini/antigravity-cli)
# and `agy acp --gemini-dir ... --app-data-dir ...` (used by T3 Code).

agy="@agy@"
store="@storeDir@"

resolve_settings_file() {
  local home=$1
  shift
  local gemini_dir=".gemini"
  local app_data_dir="antigravity-cli"

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --gemini-dir|--gemini_dir)
        if [ "$#" -ge 2 ]; then
          gemini_dir=$2
          shift 2
        else
          break
        fi
        ;;
      --gemini-dir=*|--gemini_dir=*)
        gemini_dir=${1#*=}
        shift
        ;;
      --app-data-dir|--app_data_dir)
        if [ "$#" -ge 2 ]; then
          app_data_dir=$2
          shift 2
        else
          break
        fi
        ;;
      --app-data-dir=*|--app_data_dir=*)
        app_data_dir=${1#*=}
        shift
        ;;
      --)
        break
        ;;
      *)
        shift
        ;;
    esac
  done

  local base
  case "$gemini_dir" in
    /*) base=$gemini_dir ;;
    *) base="$home/$gemini_dir" ;;
  esac

  case "$app_data_dir" in
    /*) printf '%s/settings.json\n' "$app_data_dir" ;;
    *) printf '%s/%s/settings.json\n' "$base" "$app_data_dir" ;;
  esac
}

add_sandbox_rules() {
  local home=${HOME-}
  [ -n "$home" ] && [ -d "$home" ] || return 0
  while [ "${home%/}" != "$home" ]; do home=${home%/}; done

  local paths=(
    "$store"
    /nix/var/nix/profiles
    /run/current-system
    /etc/profiles
    "$home/.nix-profile"
    "${XDG_STATE_HOME:-$home/.local/state}/nix/profiles"
  )
  local rules=() p
  for p in "${paths[@]}"; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    case "$p" in
      [!/]* | *[\(\)]* | *[[:cntrl:]]*) continue ;;
    esac
    rules+=("read_file($p)")
  done
  [ "${#rules[@]}" -gt 0 ] || return 0

  local file
  file=$(resolve_settings_file "$home" "$@")

  local target
  target=$("@coreutils@/bin/readlink" -m -- "$file" 2>/dev/null) || target=$file

  case "$target" in
    "$store"/*) return 0 ;;
  esac

  local input=/dev/null
  if [ -e "$target" ] || [ -L "$target" ]; then
    [ -f "$target" ] && [ -r "$target" ] && [ -w "$target" ] || return 0
    input=$target
  fi

  local updated
  # shellcheck disable=SC2016
  updated=$(
    "@jq@" -n --args '
      [inputs] as $docs
      | if ($docs | length) > 1 then error("more than one JSON value") else ($docs[0] // {}) end
      | if type != "object" then error("top level is not an object") else . end
      | (.permissions.allow // []) as $have
      | if ($have | type) != "array" then error("permissions.allow is not a list") else . end
      | ($ARGS.positional - $have) as $missing
      | if ($missing | length) == 0 then empty else .permissions.allow = $have + $missing end
    ' "${rules[@]}" <"$input" 2>/dev/null
  ) || return 0
  [ -n "$updated" ] || return 0

  local dir=${target%/*} tmp=
  if (umask 077 && "@coreutils@/bin/mkdir" -p -- "$dir" 2>/dev/null) &&
    tmp=$("@coreutils@/bin/mktemp" -- "$dir/.settings.json.XXXXXX" 2>/dev/null) &&
    printf '%s\n' "$updated" >"$tmp" &&
    "@coreutils@/bin/mv" -fT -- "$tmp" "$target" 2>/dev/null; then
    return 0
  else
    [ -z "$tmp" ] || "@coreutils@/bin/rm" -f -- "$tmp" 2>/dev/null
    return 0
  fi
}

add_sandbox_rules "$@"

exec -a "$0" "$agy" "$@"
