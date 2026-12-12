{ pkgs, configurations }:
let
  home = configurations.rocket.config.home-manager.users.joseph;
  units = home.systemd.user.services;
  cli = pkgs.lib.getExe (
    pkgs.lib.findFirst (p: (p.pname or "") == "codex") (throw "Missing Codex CLI") home.home.packages
  );
  server = builtins.head units.codex.Service.ExecStart;
in
assert pkgs.lib.hasPrefix "${cli} app-server " server;
assert units.codex.Unit.X-SwitchMethod == "keep-old";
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
  ${pkgs.python3.withPackages (p: [ p.websocket-client ])}/bin/python3 - "$pid" <<'PY'
  import runpy, sys
  check = runpy.run_path("${../home/codex-idle-update.py}")
  pid = int(sys.argv[1])
  assert check["server_idle"](pid)
  assert not check["server_idle"](pid + 1)
  def fixture(status, queued):
    def call(method, params):
      if method == "thread/loaded/list":
        return {"data": ["last"]} if params["cursor"] else {"data": [], "nextCursor": "next"}
      if method == "thread/read":
        return {"thread": {"status": {"type": status}}}
      assert method == "thread/queue/list"
      return {"data": queued}
    return check["idle"](call)

  assert fixture("idle", [])
  assert not fixture("idle", [{}])
  assert not fixture("active", [])
  assert not fixture("unknown", [])
  PY
  touch "$out"
''
