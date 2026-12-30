# shellcheck shell=bash
remote_action() {
  local tool=$1 server=$2 context=$3 port=$4 copy_only=$5 config desktop key value
  config=$HOME/.config/argocd/config
  if [[ $tool == kargo ]]; then config=${XDG_CONFIG_HOME:-$HOME/.config}/kargo/config; fi
  read_settings() {
    if [[ -e $config ]]; then timeout 10 yq -o=json '.' "$config"; else echo '{}'; fi
  }
  select_context() {
    read_settings | jq -e --arg name "$context" --arg server "$server" '
      .["current-context"] as $current |
      [.contexts[]? | select(if $name != "" then .name == $name
        elif $server != "" then .server == $server else .name == $current end)] |
      if $name == "" and any(.[]; .name == $current) then map(select(.name == $current)) else . end |
      if length == 1 and ($server == "" or .[0].server == $server) then .[0]
      else error("Select one matching context with --context or --server") end'
  }
  if [[ $tool == kargo && -z $server ]]; then
    server=$(read_settings | jq -er '.apiAddress // error("Specify --server for the first login")')
  fi
  if [[ $copy_only == no ]]; then
    desktop=$(timeout 5 systemctl --user show-environment --output=json)
    for key in WAYLAND_DISPLAY DISPLAY XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS XDG_CURRENT_DESKTOP XDG_SESSION_TYPE PATH BROWSER; do
      if value=$(jq -er --arg key "$key" '.[$key] // empty' <<< "$desktop"); then export "$key=$value"; fi
    done
    if [[ $tool == kargo ]]; then
      timeout 240 kargo login "$server" --sso --port "$port" >&2
    else
      if [[ -z $server ]]; then
        local selected
        selected=$(select_context)
        server=$(jq -er .server <<< "$selected")
        context=$(jq -er .name <<< "$selected")
      fi
      context=${context:-$server}
      timeout 240 argocd login "$server" --name "$context" --sso --sso-launch-browser --sso-port 8085 >&2
    fi
  fi
  if [[ $tool == kargo ]]; then
    read_settings | jq -e --arg server "$server" '
      if (.apiAddress | rtrimstr("/")) != ($server | rtrimstr("/")) then error("Unexpected server") end |
      {apiAddress,authMethod,bearerToken,refreshToken,insecureSkipTLSVerify,callbackPort} | map_values(select(. != null))'
  else
    local ctx
    ctx=$(select_context)
    read_settings | jq -e --argjson c "$ctx" '
      def one: if length == 1 then .[0] else error("Expected one server and user") end;
      {context:$c, server:([.servers[]|select(.server==$c.server)]|one),
                   user:([.users[]|select(.name==$c.user)]|one)}'
  fi
}

umask 077
tool=$1
shift
host='' server='' context='' port=8086 copy_only=no limit=270
config=$HOME/.config/argocd/config
if [[ $tool == kargo ]]; then config=${XDG_CONFIG_HOME:-$HOME/.config}/kargo/config; fi
while (($#)); do
  case $1 in
    --server) server=$2; shift ;;
    --context) [[ $tool == argocd ]]; context=$2; shift ;;
    --port) [[ $tool == kargo && $2 =~ ^[0-9]{1,5}$ ]] && ((10#$2 <= 65535)) || exit 2; port=$2; shift ;;
    --copy-only) copy_only=yes; limit=30 ;;
    --config) config=$2; shift ;;
    --help|-h) echo "$tool-remote-sso HOST [--server SERVER] [--context NAME | --port PORT] [--copy-only] [--config FILE]"; exit ;;
    -*) exit 2 ;;
    *) [[ -z $host ]]; host=$1 ;;
  esac
  shift
done
if [[ $tool == kargo && -n $server && ! $server =~ ^https?:// ]]; then server=https://$server; fi
dir=$(dirname -- "$config")
mkdir -p -- "$dir"
temp=$(mktemp -d "$dir/.remote-sso-XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
remote_desktop "$host" "$limit" "$tool" "$server" "$context" "$port" "$copy_only" > "$temp/bundle"
exec 9>"$dir/.remote-sso.lock"
flock -n 9
# shellcheck disable=SC2154
if [[ -s $config ]]; then timeout 10 yq -o=json '.' "$config"; else echo '{}'; fi |
  jq -se --arg tool "$tool" -f "$merge_filter" - "$temp/bundle" |
  timeout 10 yq -p=json -o=yaml -P '.' > "$temp/config"
test -s "$temp/config"
mv -T -- "$temp/config" "$config"
echo "$tool login copied from $host."
