{
  pkgs,
  configurations,
}:
let
  inherit (pkgs) lib;
  frameworkHome = configurations.framework.config.home-manager.users.joseph;
  rocketHome = configurations.rocket.config.home-manager.users.joseph;

  # Reference derivations built by Home Manager activation and DMS plugins so
  # preflight runs their shellcheck and JS/QML build checks without a full
  # system build.
  referencedDerivations = [
    frameworkHome.xdg.configFile."dms/plugins/emojiPicker".source
    frameworkHome.xdg.configFile."dms/plugins/frameworkPanel".source
    rocketHome.xdg.configFile."dms/plugins/emojiPicker".source
  ];
  referencedSnippets = [
    frameworkHome.home.activation.configureDockDisplays.data
    frameworkHome.home.activation.configureDocker.data
    frameworkHome.home.activation.configureAiMcp.data
    rocketHome.home.activation.configureAiMcp.data
  ];

  # Run standalone JSON-merge activation scripts in an isolated HOME to verify
  # clean creation, permission mode, and idempotency.
  exerciseHost = name: home: ''
    (
      export HOME="$TMPDIR/${name}"
      export XDG_CONFIG_HOME="$HOME/config"
      mkdir -p "$HOME" "$XDG_CONFIG_HOME"
      run() { PATH=/no-ambient-tools "$@"; }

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

    ${exerciseHost "framework" frameworkHome}
    ${exerciseHost "rocket" rocketHome}
    touch "$out"
  ''
