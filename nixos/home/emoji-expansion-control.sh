# Keep the worker alive: restarting it opens Espanso's visible Wayland sync window.
# A marker also keeps layout-triggered worker reloads disabled while the picker is open.
runtime="${XDG_RUNTIME_DIR:?}/espanso-picker"
mkdir -p "$runtime"
exec 9>"$runtime/lock"
flock 9
case "${1:?pause or resume}" in
  pause)
    if [[ ! -f "$runtime/resume" ]] && systemctl --user is-active --quiet espanso.service; then
      touch "$runtime/resume"
      espanso cmd disable
    fi
    ;;
  resume)
    if [[ -f "$runtime/resume" ]]; then
      # Retain the marker if the command fails, allowing a later retry.
      if systemctl --user is-active --quiet espanso.service; then
        espanso cmd enable
      fi
      config="$XDG_RUNTIME_DIR/espanso-niri/config/default.yml"
      if [[ -f $config ]]; then
        # A layout switch while paused can leave the next worker disabled.
        disabled=$(jq -er '.enable == false | tostring' "$config")
        if [[ $disabled == true ]]; then
          tmp=$(mktemp "$config.XXXXXX")
          trap 'rm -f "$tmp"' EXIT
          jq '.enable = true' "$config" > "$tmp"
          mv "$tmp" "$config"
        fi
      fi
      rm "$runtime/resume"
    fi
    ;;
  *) exit 2 ;;
esac
