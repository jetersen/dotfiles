"""Only restart the local Codex daemon when the staged binary differs and work is idle."""

import json
from pathlib import Path
import socket
import struct
import subprocess
import sys


def idle(call):
  cursor = None
  while True:
    page = call("thread/loaded/list", {"cursor": cursor})
    for thread in page["data"]:
      status = call("thread/read", {"threadId": thread, "includeTurns": False})["thread"]["status"]
      if status["type"] not in ("idle", "systemError"):
        return False
      if call("thread/queue/list", {"threadId": thread, "limit": 1})["data"]:
        return False
    cursor = page.get("nextCursor")
    if cursor is None:
      return True


def server_idle(pid):
  import websocket

  with socket.socket(socket.AF_UNIX) as sock:
    sock.connect(str(Path.home() / ".codex/app-server-control/app-server-control.sock"))
    # Another client could have started a separate daemon on this socket.
    if struct.unpack("3i", sock.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))[0] != pid:
      return False
    ws = websocket.create_connection("ws://localhost/", socket=sock, timeout=5, suppress_origin=True)

    def call(method, params):
      ws.send(json.dumps({"id": 1, "method": method, "params": params}))
      while True:
        response = json.loads(ws.recv())
        if response.get("id") == 1:
          return response["result"]

    try:
      call("initialize", {
        "clientInfo": {"name": "nixos_idle_update", "version": "1"},
        "capabilities": {"experimentalApi": True},
      })
      ws.send('{"method":"initialized"}')
      return idle(call)
    finally:
      ws.close()


def main(expected):
  systemctl = ["systemctl", "--user"]

  def running():
    raw = subprocess.check_output(systemctl + [
      "show", "codex.service", "--all", "-p", "MainPID,SubState,Job,NeedDaemonReload,ExecStart",
    ], text=True)
    state = dict(line.split("=", 1) for line in raw.splitlines())
    if (state["SubState"] == "running" and not state["Job"] and state["NeedDaemonReload"] == "no"
        and state["ExecStart"].startswith("{ path=" + expected + " ;")):
      return int(state["MainPID"])

  pid = running()
  if pid and Path(f"/proc/{pid}/exe").readlink() != Path(expected).resolve():
    if server_idle(pid) and running() == pid:
      subprocess.run(systemctl + ["try-restart", "codex.service"], check=True)


if __name__ == "__main__":
  main(sys.argv[1])
