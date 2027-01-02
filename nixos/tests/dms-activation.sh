# shellcheck shell=bash
set -euo pipefail
configure=$1
export HOME=$TMPDIR/desktop XDG_CONFIG_HOME=$TMPDIR/desktop/config XDG_DATA_HOME=$TMPDIR/desktop/data
export XDG_STATE_HOME=$HOME/state
export XDG_DATA_DIRS=/no-system-data
binds=$XDG_CONFIG_HOME/niri/dms/binds.kdl
settings=$XDG_CONFIG_HOME/dms/settings.json
session=$XDG_STATE_HOME/dms/session.json
wallpapers=$HOME/Pictures/Wallpapers
mkdir -p "$HOME/Pictures"
ln -s "$2" "$wallpapers"
activate() {
  PATH=/no-ambient-tools "$configure"
  jq -e '.screenshotNotify == false and
    (.barConfigs[0] | .followInterfaceStyle == false and .transparency == 0.7 and
      .islandExpandedOpacity == 1 and .leftWidgetGap == 2)' "$settings"
  jq -e --arg folder "$wallpapers" '
    .wallpaperCyclingEnabled and .wallpaperCyclingRandom and
    .wallpaperCyclingMode == "interval" and .wallpaperCyclingInterval == 3600 and
    .wallpaperCyclingFolderPath == $folder and
    ([.wallpaperFolders[] | select(.path == $folder)] | length == 1)
  ' "$session"
  test -s "$(jq -r .wallpaperPath "$session")"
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
  cp "$session" "$HOME/session"
  activate
  cmp "$binds" "$HOME/before"
  cmp "$settings" "$HOME/json"
  cmp "$session" "$HOME/session"
}
activate
jq -e --arg folder "$wallpapers" '.wallpaperPath == ($folder + "/clearnight.jpg")' "$session"
jq -e '.currentThemeCategory == "dynamic" and .currentThemeName == "dynamic"
  and (.customThemeFile | endswith("dms/themes/catppuccin/theme.json"))
  and .registryThemeVariants.catppuccin.dark.accent == "mauve"
  and .matugenScheme == "scheme-vibrant" and .matugenSpec == "dms"
  and .matugenSurfaceTint == "high" and .matugenContrast == 0' "$settings"
jq -e '(.appIdSubstitutions | length > 1) and any(.barConfigs[0].leftWidgets[];
  .id? == "workspaceSwitcher" and .workspaceIndicatorStyle == "dots" and .workspaceGap == 2 and
  .showWorkspaceApps and .showOccupiedWorkspacesOnly) and
  (.barConfigs[0] | .island == true and .islandSatellitesEnabled == true and .islandOuterGap == 0 and .islandCompactThickness == 32 and .islandReserveThickness == 38 and .centerWidgets == []) and
  (.barConfigs[0].rightWidgets[0] | .id == "sysmon" and .enabled and
    all(.metrics[]; .graph == true) and
    (.metrics[0] | .device == "cpu" and .vals == ["usage"]) and
    (.metrics[2] | (.device | startswith("gpu:")) and .vals == ["usage"]) and
    (.metrics | map(.device) | (.[0] == "cpu" and .[1] == "memory" and (.[2] | startswith("gpu:"))))) and
  (all(.barConfigs[0].rightWidgets[]; .id != "cpuUsage" and .id != "memUsage" and .id != "notificationButton")) and
  (.clipboardClickToPaste and .clipboardEnterToPaste and .screenshotAnnotate and (.screenshotConfirmRegion | not)) and
  (.wellbeingEnabled and .wellbeingBreaksEnabled) and
  (any(.notificationRules[]; .field == "appName" and .pattern == "slack" and .action == "mute")) and
  (any(.notificationRules[]; .field == "appName" and .pattern == "discord" and .action == "mute"))' "$settings"
repeat
cat > "$session" <<JSON
{"wallpaperPath":"$HOME/Pictures/LocalWallpapers/old.jpg","wallpaperTransition":"random",
 "wallpaperFolders":[{"path":"/other","recursive":true}],"nightModeEnabled":true}
JSON
activate
jq -e --arg folder "$wallpapers" '
  .wallpaperPath == ($folder + "/clearnight.jpg") and .wallpaperTransition == "random" and
  .wallpaperFolders[0] == {"path":"/other","recursive":true} and .nightModeEnabled
' "$session"
jq --arg path "$wallpapers/pawel-czerwinski.jpg" '.wallpaperPath = $path' "$session" > "$HOME/rotated"
mv "$HOME/rotated" "$session"
repeat
echo '{"currentThemeCategory":"registry","currentThemeName":"custom","matugenSpec":"2021",
       "matugenContrast":0.5,"matugenSurfaceTint":"default","screenshotNotify":true,
       "matugenScheme":"scheme-expressive","customThemeFile":"/local/theme.json",
       "registryThemeVariants":{"catppuccin":{"dark":{"accent":"blue"}}}}' > "$settings"
activate
jq -e '.currentThemeCategory == "registry" and .currentThemeName == "custom"
  and .matugenScheme == "scheme-expressive" and .matugenSpec == "2021"
  and .matugenContrast == 0.5 and .matugenSurfaceTint == "default"
  and .customThemeFile == "/local/theme.json"
  and .registryThemeVariants.catppuccin.dark.accent == "blue"' "$settings"
repeat
cat > "$settings" <<'JSON'
{"localSetting":{"keep":true},"motionDuration":2,"animationSpeed":0,"cornerRadius":12,"updaterHideWidget":true,
 "barConfigs":[{"id":"default","screenPreferences":["DP-1"],"local":17},{"id":"side","custom":42}],
 "appIdSubstitutions":[{"pattern":"my-app","replacement":"my-icon","type":"exact"}],
 "notificationRules":[{"field":"appName","matchType":"contains","pattern":"custom-app","action":"mute"}]}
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
  and (has("currentThemeCategory") or has("currentThemeName") or has("matugenScheme")
       or has("matugenSpec") or has("matugenContrast") or has("matugenSurfaceTint") | not)
  and .barConfigs[0].screenPreferences == ["DP-1"] and .barConfigs[0].local == 17
  and .barConfigs[1] == {"id":"side","custom":42} and any(.appIdSubstitutions[]; .pattern=="my-app")
  and any(.notificationRules[]; .pattern=="custom-app")
  and any(.notificationRules[]; .pattern=="slack" and .action=="mute")
  and any(.notificationRules[]; .pattern=="discord" and .action=="mute")' "$settings"
theme=$XDG_DATA_HOME/themes/adw-gtk3-dark/gtk-3.0/gtk.css
grep -F 'test_color' "$theme"
cp "$theme" "$HOME/theme"
repeat
cmp "$theme" "$HOME/theme"
grep -F 'local stylesheet' "$dir/gtk.css"
test "$(grep -c @import "$dir/gtk.css")" = 1
