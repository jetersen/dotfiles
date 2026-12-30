# shellcheck shell=bash
# shellcheck source=/dev/null
source "$HOME/.config/shell/clone.bash"

cws() {
  cd ~/git || return
}

dotenv() {
  local env_file="${1:-.env}"
  if [[ ! -f "$env_file" ]]; then
    echo "No .env file found"
    return 1
  fi
  while IFS= read -r line; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    local key="${line%%=*}"
    local value="${line#*=}"
    export "$(echo "$key" | xargs)=$(echo "$value" | xargs)"
  done < "$env_file"
}
