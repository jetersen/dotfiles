{ pkgs, packages }:
let
  scripts = ../assets/scripts;
in
pkgs.runCommand "tooling-unit-checks"
  {
    nativeBuildInputs = with pkgs; [
      bash
      util-linux
      sox
      jq
      yq-go
      gawk
      sqlite
      curl
      zip
      packages.session-tools
      packages.agentsview
    ];
  }
  ''
    export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/runtime PATH="$TMPDIR/bin:$PATH"
    mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$TMPDIR/bin"
    cat ${scripts}/remote-desktop.sh ${scripts}/remote-clip.sh > clip
    cat ${scripts}/remote-desktop.sh ${scripts}/remote-sso.sh > sso
    export merge_filter=${scripts}/remote-sso.jq
    bash ${../../tests/remote-desktop.sh}
    bash ${../../tests/desktop-tools.sh} ${../home/emoji-expansion-control.sh} ${../packages/emoji-shortcodes.jq} ${../modules/pc2mqtt-audio.sh}
    substitute ${../hosts/rocket/agent-observability/backup.sh} backup \
      --replace-fail /media/games "$TMPDIR"
    bash ${../../tests/agent-history.sh}
    touch "$out"
  ''
