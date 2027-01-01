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
      packages.session-tools
    ];
  }
  ''
    export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/runtime PATH="$TMPDIR/bin:$PATH"
    mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$TMPDIR/bin"
    cat ${scripts}/remote-desktop.sh ${scripts}/remote-clip.sh > clip
    cat ${scripts}/remote-desktop.sh ${scripts}/remote-sso.sh > sso
    export merge_filter=${scripts}/remote-sso.jq
    bash ${./remote-desktop.sh}
    bash ${./desktop-tools.sh} ${../packages/emoji-shortcodes.jq} ${../modules/pc2mqtt-audio.sh}
    cp ${../modules/agent-observability/backup.sh} backup
    bash ${./agent-history.sh}
    bash ${./antigravity-wrapper.sh} ${../packages/antigravity-wrapper.sh}
    touch "$out"
  ''
