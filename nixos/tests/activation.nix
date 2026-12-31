{
  pkgs,
  configurations,
}:
let
  inherit (pkgs) lib;
  deployHosts = builtins.sort builtins.lessThan (
    builtins.filter (name: name != "installer") (builtins.attrNames configurations)
  );
  desktopHosts = builtins.filter (
    name: configurations.${name}.config.dotfiles.desktop.enable or false
  ) deployHosts;
  hostHome = name: configurations.${name}.config.home-manager.users.joseph;

  # Reference derivations built by Home Manager activation and DMS plugins so
  # preflight runs their shellcheck and JS/QML build checks without a full
  # system build.
  referencedDerivations = lib.concatMap (
    name:
    let
      xdg = (hostHome name).xdg.configFile;
    in
    lib.optional (xdg ? "dms/plugins/emojiPicker") xdg."dms/plugins/emojiPicker".source
    ++ lib.optional (xdg ? "dms/plugins/frameworkPanel") xdg."dms/plugins/frameworkPanel".source
  ) desktopHosts;
  referencedSnippets = lib.concatMap (
    name:
    let
      act = (hostHome name).home.activation;
    in
    [
      act.configureAiMcp.data
    ]
    ++ lib.optional (act ? configureDocker) act.configureDocker.data
    ++ lib.optional (act ? configureDockDisplays) act.configureDockDisplays.data
  ) deployHosts;

  # Run standalone JSON-merge activation scripts in an isolated HOME to verify
  # clean creation, permission mode, and idempotency.
  exerciseHost =
    name:
    let
      cfg = configurations.${name}.config;
      home = cfg.home-manager.users.joseph;
      hasDesktop = cfg.dotfiles.desktop.enable or false;
    in
    ''
      (
        export HOME="$TMPDIR/${name}"
        export XDG_CONFIG_HOME="$HOME/config"
        mkdir -p "$HOME" "$XDG_CONFIG_HOME"
        run() { PATH=/no-ambient-tools "$@"; }

        ${lib.optionalString hasDesktop ''
          ${home.home.activation.configurePear.data}
          jq -e '.options.tray == true and .plugins["video-toggle"].hideVideo == true' \
            "$XDG_CONFIG_HOME/YouTube Music/config.json" >/dev/null
          cp "$XDG_CONFIG_HOME/YouTube Music/config.json" "$HOME/pear.before"
          ${home.home.activation.configurePear.data}
          cmp "$HOME/pear.before" "$XDG_CONFIG_HOME/YouTube Music/config.json"

          ${home.home.activation.configureMusicAssistant.data}
          jq -e '.volume_control_mode == "software" and .discord_rpc_enabled == true' \
            "$XDG_CONFIG_HOME/music-assistant-companion/settings.json" >/dev/null
          test "$(stat -c %a "$XDG_CONFIG_HOME/music-assistant-companion/settings.json")" = "600"
          cp "$XDG_CONFIG_HOME/music-assistant-companion/settings.json" "$HOME/ma.before"
          ${home.home.activation.configureMusicAssistant.data}
          cmp "$HOME/ma.before" "$XDG_CONFIG_HOME/music-assistant-companion/settings.json"
        ''}

        ${home.home.activation.configureClaudeSettings.data}
        jq -e '.attribution.commit == "" and .attribution.pr == ""' \
          "$HOME/.claude/settings.json" >/dev/null
        test "$(stat -c %a "$HOME/.claude/settings.json")" = "600"
        cp "$HOME/.claude/settings.json" "$HOME/claude.before"
        ${home.home.activation.configureClaudeSettings.data}
        cmp "$HOME/claude.before" "$HOME/.claude/settings.json"

        ${home.home.activation.configureT3Typography.data}
        jq -e '.fontFamilySans | contains("Inter Variable")' \
          "$HOME/.t3/userdata/client-settings.json" >/dev/null
        test "$(stat -c %a "$HOME/.t3/userdata/client-settings.json")" = "600"
        cp "$HOME/.t3/userdata/client-settings.json" "$HOME/t3.before"
        ${home.home.activation.configureT3Typography.data}
        cmp "$HOME/t3.before" "$HOME/.t3/userdata/client-settings.json"
      )
    '';
in
pkgs.runCommand "activation-scripts"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.jq
    ];
  }
  ''
    set -euo pipefail
    for path in ${lib.escapeShellArgs (map toString referencedDerivations)}; do
      test -e "$path"
    done
    cat <<'EOF' > "$TMPDIR/referenced-activations.txt"
    ${lib.concatStringsSep "\n" referencedSnippets}
    EOF
    test -s "$TMPDIR/referenced-activations.txt"

    ${lib.concatMapStringsSep "\n" exerciseHost deployHosts}
    touch "$out"
  ''
