{
  config,
  lib,
  pkgs,
  osConfig,
  dmsSource,
  dmsCommonSource,
  ...
}:
let
  emojiShortcodes = pkgs.callPackage ../packages/emoji-shortcodes.nix { };
  emojiPickerSource = pkgs.fetchFromGitHub {
    owner = "hthienloc";
    repo = "dms-plugins";
    rev = "57b8796638d8045105735e50d26af34d131db2db";
    hash = "sha256-5eQ2lyHfkIYwlSsapK291VqGA221LdkWOsGVo7iECfY=";
  };
  # Dux may cache sibling QML types via the stable Home Manager symlink.
  # Version both entrypoints and import their siblings from the immutable store.
  emojiPicker = pkgs.runCommand "dms-emoji-picker" { } ''
    cp -r ${emojiPickerSource}/emojiPicker "$out"
    chmod -R u+w "$out"
    ${pkgs.patch}/bin/patch -d "$out" -p1 < ${../patches/dms/emoji-search.patch}
    cp ${emojiShortcodes}/EmojiShortcodes.js "$out/EmojiShortcodes.js"
    cp ${emojiShortcodes}/LICENSE-gemoji "$out/LICENSE-gemoji"
    ${pkgs.nodejs}/bin/node ${../tests/test_emoji_search.mjs} "$out"
    version=$(basename "$out")
    mkdir "$out/$version"
    for name in EmojiPicker EmojiPickerSettings; do
      printf 'import QtQuick\nimport "file:%s" as Packaged\nPackaged.%s {}\n' "$out" "$name" > "$out/$version/$name.qml"
    done
    ${lib.getExe pkgs.jq} --arg root "./$version/" '
      .component = ($root + "EmojiPicker.qml") | .settings = ($root + "EmojiPickerSettings.qml")
    ' "$out/plugin.json" > "$out/manifest"
    mv "$out/manifest" "$out/plugin.json"
  '';
  kdePaletteTemplate = pkgs.writeText "kdeglobals-template.colors" (
    builtins.readFile "${dmsSource}/quickshell/matugen/templates/kcolorscheme.colors"
    + ''

      [Icons]
      Theme=Papirus-Dark
    ''
  );
  t3Theme = pkgs.writeText "t3code-theme.json" (builtins.toJSON (import ./t3code-theme.nix));
  t3Themes = "~/.t3/userdata/themes";
  activation = import ./dms-activation.nix {
    inherit
      config
      lib
      pkgs
      osConfig
      dmsSource
      dmsCommonSource
      ;
  };
in
{
  home.activation.configureDms = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe activation.configureDms}
  '';

  home.activation.configureDmsPlugins = lib.hm.dag.entryAfter [ "configureDms" ] ''
    run ${lib.getExe activation.configurePlugins}
  '';

  xdg.configFile = {
    "dms/plugins/emojiPicker".source = emojiPicker;
    "matugen/config.toml".source = (pkgs.formats.toml { }).generate "matugen-config.toml" {
      config = { };
      templates.kdeglobals = {
        input_path = "${kdePaletteTemplate}";
        output_path = "${config.xdg.configHome}/kdeglobals";
        post_hook = "${pkgs.dbus}/bin/dbus-send --session --type=signal /KGlobalSettings org.kde.KGlobalSettings.notifyChange int32:0 int32:0";
      };
      # T3 watches this directory. Publish a complete file without reselecting the theme.
      templates.t3code = {
        input_path = "${t3Theme}";
        output_path = "${t3Themes}/.dux.tmp";
        post_hook = "${pkgs.coreutils}/bin/mv -fT ${t3Themes}/.dux.tmp ${t3Themes}/dux.json";
      };
    };
    "dms/themes/catppuccin/theme.json".source = ../assets/config/dms/themes/catppuccin/theme.json;
  };
}
