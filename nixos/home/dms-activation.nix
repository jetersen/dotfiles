{
  config,
  lib,
  pkgs,
  osConfig,
  dmsSource,
  dmsCommonSource,
}:
let
  jsonMerge = import ../lib/json-merge.nix { inherit lib pkgs; };
  dms = lib.escapeShellArg (lib.getExe osConfig.programs.dux-shell.package);
  factoryBinds = pkgs.runCommand "niri-factory-binds.kdl" { } ''
    substitute ${dmsSource}/core/internal/config/embedded/niri-binds.kdl "$out" \
      --replace-fail '{{TERMINAL_COMMAND}}' alacritty
  '';
  dmsAppIdDefaults =
    pkgs.runCommand "dms-app-id-defaults.json" { nativeBuildInputs = [ pkgs.nodejs ]; }
      ''
        node ${./read-dms-app-id-defaults.mjs} ${dmsSource} ${dmsCommonSource} > "$out"
      '';
  dmsSettings = pkgs.writeText "dms-settings.json" (
    builtins.toJSON (
      (import ./dms-settings.nix {
        enableFprint = osConfig.services.fprintd.enable;
        inherit (osConfig.dotfiles.dms) showBatteryWidget sysmonGpuPciId;
      })
      // osConfig.dotfiles.dms.extraSettings
      // {
        customThemeFile = "${config.xdg.configHome}/dms/themes/catppuccin/theme.json";
        cursorSettings = {
          theme = config.home.pointerCursor.name;
          size = config.home.pointerCursor.size;
        };
      }
    )
  );
  configureDms = pkgs.writeShellApplication {
    name = "configure-dms";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.jq
      pkgs.gnugrep
      pkgs.gnused
      osConfig.programs.niri.package
    ];
    derivationArgs.postCheck = ''
      PATH=${
        lib.makeBinPath [
          pkgs.coreutils
          pkgs.diffutils
          pkgs.jq
          pkgs.gnugrep
        ]
      } ${pkgs.bash}/bin/bash ${../tests/dms-activation.sh} "$target" ${
        config.home.file."Pictures/Wallpapers".source
      }
    '';
    text = ''
      ${jsonMerge.shellFunction}
      config_dir="''${XDG_CONFIG_HOME:-$HOME/.config}"
      mkdir -p "$config_dir/niri/dms"
      merge_json "$config_dir/dms/settings.json" \
        --slurpfile overlay ${dmsSettings} \
        --slurpfile appIdDefaults ${dmsAppIdDefaults} \
        -f ${./merge-dms-settings.jq}

      # Dux only uses an explicit cycling folder while the current image belongs to it.
      wallpapers="$HOME/Pictures/Wallpapers"
      merge_json --slurp "''${XDG_STATE_HOME:-$HOME/.local/state}/dms/session.json" \
        --arg folder "$wallpapers" -f ${./merge-dms-session.jq} --args "$wallpapers"/*

      if [[ -s "$config_dir/gtk-3.0/dank-colors.css" && -s "$config_dir/gtk-4.0/dank-colors.css" ]]; then
        export XDG_DATA_DIRS="${pkgs.adw-gtk3}/share:''${XDG_DATA_DIRS:-/run/current-system/sw/share}"
        ${pkgs.bash}/bin/bash ${osConfig.programs.dux-shell.package}/share/quickshell/dms/scripts/gtk.sh "$config_dir" apply false
        # DMS returns 3 when the generated colors are already current.
        ${pkgs.bash}/bin/bash ${osConfig.programs.dux-shell.package}/share/quickshell/dms/scripts/gtk.sh "$config_dir" patch false || {
          status=$?
          if [[ "$status" != 3 ]]; then exit "$status"; fi
        }
      fi

      # Seed writable bindings from DMS's own factory template once.
      if [[ ! -s "$config_dir/niri/dms/binds.kdl" ]]; then
        install -m 644 ${factoryBinds} "$config_dir/niri/dms/binds.kdl"
      fi

      # Reserve Alt+Space for switching keyboard layouts, including on first login.
      ${dms} keybinds remove niri Alt+Space

      # Keep both hosts on DMS screenshots, including bindings seeded by older Niri defaults.
      for key in Print XF86Launch1; do
        ${dms} keybinds set niri "$key" 'spawn "dms" "screenshot"' --desc 'Screenshot: Region'
        ${dms} keybinds set niri "Ctrl+$key" 'spawn "dms" "screenshot" "full"' --desc 'Screenshot: Full Screen'
        ${dms} keybinds set niri "Alt+$key" 'spawn "dms" "screenshot" "window"' --desc 'Screenshot: Window'
      done
    '';
  };
  plugins = {
    emojiPicker = {
      enabled = true;
      defaultAction = "paste";
    };
  };
  pluginSettings = pkgs.writeText "dms-plugins.json" (builtins.toJSON plugins);
  configurePlugins = jsonMerge.mkApp {
    name = "configure-dms-plugins";
    target = "\${XDG_CONFIG_HOME:-$HOME/.config}/dms/plugin_settings.json";
    overlay = pluginSettings;
    filter = "del(.storageMonitor) * $overlay[0]";
  };
in
{
  inherit
    configureDms
    configurePlugins
    dmsSettings
    pluginSettings
    ;
}
