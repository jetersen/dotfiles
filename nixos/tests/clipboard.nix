{ pkgs }:
let
  systemctl = pkgs.writeShellScriptBin "systemctl" ''
    echo "$XDG_RUNTIME_DIR" > queried
    echo "$SESSION"
  '';
in
pkgs.runCommand "wayland-clipboard"
  {
    nativeBuildInputs = [
      systemctl
      pkgs.jq
    ];
  }
  ''
    unset XDG_RUNTIME_DIR WAYLAND_DISPLAY
    export SESSION='{"WAYLAND_DISPLAY":"wayland-1","PATH":"bad"}' EXPECTED_PATH=$PATH
    probe() {
      bash ${../home/wayland-clipboard.sh} bash -ec '
        test "$PATH" = "$EXPECTED_PATH"
        test "$1" = --primary && test "$2" = "argument with spaces" || exit 1
        echo "$XDG_RUNTIME_DIR ''${WAYLAND_DISPLAY-unset}"
      ' _ --primary "argument with spaces"
    }
    runtime=/run/user/$(id -u)
    test "$(probe)" = "$runtime wayland-1"
    test "$(cat queried)" = "$runtime"
    rm queried
    test "$(WAYLAND_DISPLAY=custom probe)" = "$runtime custom"
    test "$(XDG_RUNTIME_DIR=/custom WAYLAND_DISPLAY=custom probe)" = "/custom custom"
    test ! -e queried
    test "$(SESSION=invalid probe)" = "$runtime unset"
    touch "$out"
  ''
