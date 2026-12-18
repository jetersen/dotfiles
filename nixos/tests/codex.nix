{
  pkgs,
  configurations,
  checker,
}:
let
  home = configurations.rocket.config.home-manager.users.joseph;
  units = home.systemd.user.services;
  cli =
    pkgs.lib.getExe
      (pkgs.lib.findFirst (p: (p.pname or "") == "codex") (throw "Missing Codex CLI") home.home.packages)
      .unwrapped;
  server = builtins.head units.codex.Service.ExecStart;
in
assert pkgs.lib.hasPrefix "${cli} app-server " server;
assert units.codex.Unit.X-SwitchMethod == "keep-old";
# The codex launcher starts the daemon on first use instead of at login.
assert !(units.codex ? Install);
pkgs.runCommand "codex-local-daemon" { nativeBuildInputs = [ pkgs.bubblewrap ]; } ''
  export HOME=$TMPDIR CODEX_HOME=$TMPDIR/.codex TMPDIR=$TMPDIR/tmp
  mkdir -p "$TMPDIR"
  mkdir -m 700 "$CODEX_HOME"
  ${server} &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
  for i in {1..100}; do
    test -S "$CODEX_HOME/app-server-control/app-server-control.sock" && break
    sleep 0.1
  done
  ${cli} app-server daemon version | ${pkgs.lib.getExe pkgs.jq} -e \
    '.status == "running" and .cliVersion == .appServerVersion'
  check=${pkgs.lib.getExe checker}
  "$check" codex --check "$pid"
  status=0
  "$check" codex --check "$((pid + 1))" || status=$?
  test "$status" = 1
  touch "$out"
''
