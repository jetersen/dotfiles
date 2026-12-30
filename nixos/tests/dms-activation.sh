# shellcheck shell=bash
set -euo pipefail
configure=$1
export HOME=$TMPDIR/desktop XDG_CONFIG_HOME=$TMPDIR/desktop/config XDG_DATA_HOME=$TMPDIR/desktop/data
export XDG_DATA_DIRS=/no-system-data
binds=$XDG_CONFIG_HOME/niri/dms/binds.kdl
settings=$XDG_CONFIG_HOME/dms/settings.json
activate() {
  PATH=/no-ambient-tools "$configure"
  for key in Print XF86Launch1; do
    grep -E "^[[:space:]]*$key " "$binds" | grep -F 'spawn "dms" "screenshot";'
    grep -E "^[[:space:]]*Ctrl[+]$key " "$binds" | grep -F 'spawn "dms" "screenshot" "full";'
    grep -E "^[[:space:]]*Alt[+]$key " "$binds" | grep -F 'spawn "dms" "screenshot" "window";'
  done
  if grep -F 'Alt+Space' "$binds"; then exit 1; fi
}
repeat() {
  cp "$binds" "$HOME/before"
  cp "$settings" "$HOME/json"
  activate
  cmp "$binds" "$HOME/before"
  cmp "$settings" "$HOME/json"
}
activate
jq -e '(.appIdSubstitutions | length > 1) and any(.barConfigs[0].leftWidgets[];
  .id? == "workspaceSwitcher" and .workspaceIndicatorStyle == "dots" and
  .showWorkspaceApps and .showOccupiedWorkspacesOnly) and
  (.barConfigs[0].rightWidgets[0] | .id == "sysmon" and .enabled and
    (.metrics | map(.device) | (.[0] == "cpu" and .[1] == "memory" and (.[2] | startswith("gpu:"))))) and
  (all(.barConfigs[0].rightWidgets[]; .id != "cpuUsage" and .id != "memUsage"))' "$settings"
repeat
cat > "$settings" <<'JSON'
{"localSetting":{"keep":true},"motionDuration":2,"animationSpeed":0,"cornerRadius":12,"updaterHideWidget":true,
 "barConfigs":[{"id":"default","screenPreferences":["DP-1"],"local":17},{"id":"side","custom":42}],
 "appIdSubstitutions":[{"pattern":"my-app","replacement":"my-icon","type":"exact"}]}
JSON
{
  echo 'binds {'
  for key in Print XF86Launch1; do
    echo " $key { screenshot; }"
    echo " Ctrl+$key { screenshot-screen; }"
    echo " Alt+$key { screenshot-window; }"
  done
  echo ' Mod+F11 repeat=false allow-when-locked=true hotkey-overlay-title="Keep me" { spawn "keep-me"; }'
  echo ' Mod+Print { spawn "satty"; }'
  echo '}'
} > "$binds"
for dir in "$XDG_CONFIG_HOME"/gtk-{3,4}.0; do
  mkdir -p "$dir"
  printf '%s\n' '/* BEGIN DMS OVERRIDE */' '@define-color test_color #123456;' '/* END DMS OVERRIDE */' > "$dir/dank-colors.css"
  echo '/* local stylesheet */' > "$dir/gtk.css"
done
activate
grep -F 'spawn "satty"' "$binds"
for attr in repeat=false allow-when-locked=true 'hotkey-overlay-title="Keep me"'; do
  grep -F keep-me "$binds" | grep -F "$attr"
done
jq -e '.localSetting.keep and .motionDuration == -1 and .radiusStrength == 0
  and .windSpeedUnit == "kmh" and .screenshotAnnotate == true
  and (has("animationSpeed") | not) and (has("cornerRadius") | not) and (has("updaterHideWidget") | not)
  and (.customThemeFile | endswith("dms/themes/catppuccin/theme.json"))
  and .barConfigs[0].screenPreferences == ["DP-1"] and .barConfigs[0].local == 17
  and .barConfigs[1] == {"id":"side","custom":42} and any(.appIdSubstitutions[]; .pattern=="my-app")' "$settings"
theme=$XDG_DATA_HOME/themes/adw-gtk3-dark/gtk-3.0/gtk.css
grep -F 'test_color' "$theme"
cp "$theme" "$HOME/theme"
repeat
cmp "$theme" "$HOME/theme"
grep -F 'local stylesheet' "$dir/gtk.css"
test "$(grep -c @import "$dir/gtk.css")" = 1
