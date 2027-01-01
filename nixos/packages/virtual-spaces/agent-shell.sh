# shellcheck shell=bash
# Auto-inject each agent session's private virtual-spaces DISPLAY into its shells.
#
# Adapted from pingdotgg/t3os (MIT License).
# Codex uses BASH_ENV; Claude Code passes a socket stdin for heredocs (where Bash
# skips BASH_ENV), so its SessionStart hook also sources this file via CLAUDE_ENV_FILE.
# Use only shell builtins so repeated command invocations stay zero-fork.
case ${VIRTUAL_SPACES_AGENT:-} in
  claude) _vs_key=${CLAUDE_CODE_SESSION_ID:-} ;;
  codex) _vs_key=${CODEX_THREAD_ID:-} ;;
  *) _vs_key=${CLAUDE_CODE_SESSION_ID:-${CODEX_THREAD_ID:-}} ;;
esac
if [[ $_vs_key =~ ^[a-zA-Z0-9-]{1,64}$ ]]; then
  if [[ -n ${VIRTUAL_SPACES_DISPLAY:-} ]]; then
    if [[ ${VIRTUAL_SPACES_SCREEN:-} != "$_vs_key $VIRTUAL_SPACES_DISPLAY" ]]; then
      export DISPLAY="$VIRTUAL_SPACES_DISPLAY" VIRTUAL_SPACES_SCREEN="$_vs_key $VIRTUAL_SPACES_DISPLAY"
      unset WAYLAND_DISPLAY
    fi
  elif [[ -n ${VIRTUAL_SPACES_SCREEN:-} && ${DISPLAY:-} == "${VIRTUAL_SPACES_SCREEN#* }" &&
    ${VIRTUAL_SPACES_SCREEN% *} != "$_vs_key" ]]; then
    unset DISPLAY VIRTUAL_SPACES_SCREEN
  fi
  if [[ -z ${VIRTUAL_SPACES_DISPLAY:-} && -O /tmp/virtual-spaces && ! -L /tmp/virtual-spaces &&
    -r /tmp/virtual-spaces/by-key/$_vs_key ]] &&
    read -r _vs_display <"/tmp/virtual-spaces/by-key/$_vs_key" &&
    [[ ${VIRTUAL_SPACES_SCREEN:-} != "$_vs_key $_vs_display" ]] &&
    [[ $_vs_display =~ ^:1[0-9][0-9]$ && -S /tmp/.X11-unix/X${_vs_display#:} ]]; then
    export DISPLAY="$_vs_display" VIRTUAL_SPACES_SCREEN="$_vs_key $_vs_display"
    unset WAYLAND_DISPLAY
  fi
fi
unset _vs_key _vs_display
