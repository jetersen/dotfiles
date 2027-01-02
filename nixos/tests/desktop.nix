{
  pkgs,
  inputs,
  configurations,
}:
let
  inherit (pkgs) lib;
  desktopHosts = builtins.sort builtins.lessThan (
    builtins.filter (
      name: name != "installer" && (configurations.${name}.config.dotfiles.desktop.enable or false)
    ) (builtins.attrNames configurations)
  );
  hosts = map (
    name:
    let
      osConfig = configurations.${name}.config;
      config = osConfig.home-manager.users.joseph;
      activation = import ../home/dms-activation.nix {
        inherit
          config
          osConfig
          lib
          ;
        pkgs = configurations.${name}.pkgs;
        dmsSource = inputs.dms;
        dmsCommonSource = inputs.dms.inputs.dank-qml-common;
      };
      niriFiles = lib.filterAttrs (name: _: lib.hasPrefix "niri/" name) config.xdg.configFile;
    in
    assert lib.assertMsg (
      lib.hasInfix (builtins.unsafeDiscardStringContext (lib.getExe activation.configureDms)) config.home.activation.configureDms.data
      && lib.hasInfix (builtins.unsafeDiscardStringContext (lib.getExe activation.configurePlugins)) config.home.activation.configureDmsPlugins.data
    ) "${name}: test the configurators wired into Home Manager activation";
    assert lib.assertMsg (
      builtins.elem "linkGeneration" config.home.activation.configureDms.after
      && builtins.elem "configureDms" config.home.activation.configureDmsPlugins.after
    ) "${name}: preserve DMS settings/plugin activation order";
    {
      inherit name;
      configure = lib.getExe activation.configureDms;
      plugins = lib.getExe activation.configurePlugins;
      inherit (activation) pluginSettings;
      settings = activation.dmsSettings;
      matugenConfig = config.xdg.configFile."matugen/config.toml".source;
      wallpapers = config.home.file."Pictures/Wallpapers".source;
      niri = lib.getExe osConfig.programs.niri.package;
      files = lib.mapAttrs (
        fileName: file:
        toString (
          builtins.path {
            path = file.source;
            name = builtins.baseNameOf fileName;
          }
        )
      ) niriFiles;
    }
  ) desktopHosts;
  checkHost = host: ''
    export HOME="$TMPDIR/${host.name}"
    export XDG_CONFIG_HOME="$HOME/config" XDG_DATA_HOME="$HOME/data"
    mkdir -p "$HOME/Pictures"
    ln -s ${host.wallpapers} "$HOME/Pictures/Wallpapers"
    PATH=/no-ambient-tools ${host.configure}
    test -s "$(jq -r .wallpaperPath "$HOME/.local/state/dms/session.json")"
    # Render the installed T3 template without running the KDE session hook.
    sed -n '/^\[config\]$/p; /^\[templates\.t3code\]$/,/^$/p' ${host.matugenConfig} > t3.toml
    theme="$HOME/.t3/userdata/themes/dux.json"
    matugen color hex '#6273ba' -c "$PWD/t3.toml"
    firstAccent=$(jq -er .colors.accent "$theme")
    matugen color hex '#643a8e' -m light -c "$PWD/t3.toml"
    jq -e --arg first "$firstAccent" '
      .appearance == "dark" and .colors.canvas != .variants.light.canvas and
      .colors.accent != $first and .colors.accent != .variants.light.accent and
      (. as $theme | .css | contains(".chat-markdown-codeblock") and
        contains($theme.colors.accent) and contains($theme.variants.light.accent) and
        (contains("{{") | not)) and
      all((.colors, .variants.light)[]; test("^#[0-9a-fA-F]{6}$"))
    ' "$theme"
    jq -e --slurpfile managed ${host.settings} '
      .enableFprint == $managed[0].enableFprint and .barConfigs == $managed[0].barConfigs
    ' "$XDG_CONFIG_HOME/dms/settings.json"
    while IFS= read -r key; do
      grep -Eq "^[[:space:]]*property[[:space:]]+[^[:space:]]+[[:space:]]+$key[[:space:]]*:" ${frameworkDms}/share/quickshell/dms/Common/SettingsData.qml || {
        echo "${host.name}: unmanaged or retired Dux Shell setting key: $key" >&2
        exit 1
      }
    done < <(jq -r 'keys[]' ${host.settings})
    plugins="$XDG_CONFIG_HOME/dms/plugin_settings.json"
    for mode in fresh existing; do
      if [[ $mode == existing ]]; then
        jq 'map_values({enabled:false,localOption:7,defaultAction:"copy"}) + {custom:{option:9},storageMonitor:{enabled:true}}' ${host.pluginSettings} > "$plugins"
      fi
      PATH=/no-ambient-tools ${host.plugins}
      jq -e --slurpfile managed ${host.pluginSettings} --arg mode "$mode" '
        . as $actual | contains($managed[0]) and (has("storageMonitor") | not) and
        ($mode == "fresh" or (.custom.option == 9 and all($managed[0] | keys[]; $actual[.].localOption == 7)))
      ' "$plugins"
      cp "$plugins" before
      PATH=/no-ambient-tools ${host.plugins}
      cmp before "$plugins"
    done
    ${lib.concatLines (
      lib.mapAttrsToList (name: file: ''
        install -Dm644 ${file} "$XDG_CONFIG_HOME/${name}"
      '') host.files
    )}
    jq -Res -f ${./niri-rules.jq} "$XDG_CONFIG_HOME/niri/cfg/shared-rules.kdl"
    ${host.niri} validate -c "$XDG_CONFIG_HOME/niri/config.kdl"
  '';
  frameworkDms = configurations.${builtins.head desktopHosts}.config.programs.dux-shell.package;
in
pkgs.runCommand "desktop-activation-settings"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.matugen
      pkgs.nodejs
    ];
  }
  ''
    ${lib.concatMapStringsSep "\n" checkHost hosts}
    # Source-level state logic only: this does not simulate a Wayland session.
    node ${./test_dms_screen_idle.mjs} ${frameworkDms}/share/quickshell/dms/Services/IdleService.qml
    touch "$out"
  ''
