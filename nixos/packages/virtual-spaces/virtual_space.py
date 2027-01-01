#!/usr/bin/env python3
"""Per-agent isolated X11 virtual displays ("spaces") for NixOS.

Adapted from pingdotgg/t3os (MIT License).

The daemon (virtual-spaced.service) listens on /tmp/virtual-spaces/ctl.sock.
Each agent session's desktop-mcp server opens one connection and sends
{"op": "create"}. When that connection closes, the daemon retains the space
for 30 minutes (up to 3 waiting spaces) for reconnection with the same key,
then sweeps residual processes and stops virtual-space-N.slice.

  virtual-space daemon      run the daemon (systemd user service)
  virtual-space list        live spaces: N, display, VNC port, label
  virtual-space view N      open space N full screen, view only
  virtual-space hold        create a space and hold it until Ctrl+C
"""

import contextlib
import ctypes
import errno
import functools
import glob
import itertools
import json
import os
import re
import secrets
import shutil
import signal
import socket
import socketserver
import string
import struct
import subprocess
import sys
import threading
import time
from stat import S_ISDIR, S_ISSOCK

DIR = "/tmp/virtual-spaces"
SOCK = f"{DIR}/ctl.sock"
BY_KEY = f"{DIR}/by-key"
AGENTS = {"claude", "codex", "antigravity"}
TMUX = "tmux: server"
HOME = os.path.expanduser("~")
CONFIG_DIR = f"{HOME}/.config/virtual-spaces"
CACHE_DIR = f"{HOME}/.cache/virtual-spaces"
STATE_DIR = f"{HOME}/.local/state/virtual-spaces"
VNCPASSWD = f"{CONFIG_DIR}/vncpasswd"
VNCPASSWD_PLAIN = f"{CONFIG_DIR}/vnc-password"
LIBCRYPTO = os.environ.get("VIRTUAL_SPACES_LIBCRYPTO", "libcrypto.so.3")
OPENBOX_RC = os.environ.get("VIRTUAL_SPACES_OPENBOX_RC", "")
SHARE_TAILSCALE = os.environ.get("VIRTUAL_SPACES_SHARE_TAILSCALE", "1") != "0"
MAX = 40
KEEP = 30 * 60
KEEP_MAX = 3


def display(n: int) -> str:
    return f":{100 + n}"


def x_socket(n: int) -> str:
    return f"/tmp/.X11-unix/X{100 + n}"


def port(n: int) -> int:
    return 5910 + n


def ensure_vnc_password() -> None:
    if os.path.exists(VNCPASSWD) and os.path.getsize(VNCPASSWD) >= 8:
        return
    os.makedirs(CONFIG_DIR, mode=0o700, exist_ok=True)
    alphabet = string.ascii_letters + string.digits
    plain = "".join(secrets.choice(alphabet) for _ in range(8))
    enc = subprocess.run(
        ["vncpasswd", "-f"],
        input=(plain + "\n").encode(),
        capture_output=True,
        check=True,
    ).stdout
    tmp = f"{VNCPASSWD}.tmp.{os.getpid()}"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(enc)
    os.replace(tmp, VNCPASSWD)
    plain_tmp = f"{VNCPASSWD_PLAIN}.tmp.{os.getpid()}"
    pfd = os.open(plain_tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(pfd, "w") as f:
        f.write(plain + "\n")
    os.replace(plain_tmp, VNCPASSWD_PLAIN)


def tailscale(*args: str) -> str:
    return subprocess.run(
        ["tailscale", *args],
        capture_output=True,
        text=True,
        errors="replace",
        timeout=5,
        check=True,
    ).stdout


def forwards() -> dict:
    if json.loads(tailscale("status", "--json", "--peers=false"))["BackendState"] != "Running":
        raise ConnectionError
    return (json.loads(tailscale("serve", "status", "--json")) or {}).get("TCP") or {}


def in_space(
    n: int,
    *argv: str,
    cwd: str | None = None,
    unit: str | None = None,
    options: tuple[str, ...] = (),
) -> None:
    subprocess.run(
        [
            "systemd-run",
            "--user",
            "--quiet",
            "--collect",
            "--expand-environment=no",
            f"--slice=virtual-space-{n}.slice",
            "-E",
            f"DISPLAY={display(n)}",
            *([f"--working-directory={cwd}"] if cwd else []),
            *([f"--unit={unit}", "--property=ExitType=cgroup"] if unit else []),
            *options,
            "--",
            *argv,
        ],
        check=True,
    )


def des(key: bytes, data: bytes, encrypt: bool) -> bytes:
    """DES as VNC auth uses it (bit-reversed key bytes via 3DES-ECB)."""
    crypto = ctypes.CDLL(LIBCRYPTO)
    crypto.EVP_CIPHER_CTX_new.restype = crypto.EVP_des_ede3_ecb.restype = ctypes.c_void_p
    context = ctypes.c_void_p(crypto.EVP_CIPHER_CTX_new())
    cipher = ctypes.c_void_p(crypto.EVP_des_ede3_ecb())
    key = bytes(int(f"{byte:08b}"[::-1], 2) for byte in key) * 3
    out, size = ctypes.create_string_buffer(len(data) + 8), ctypes.c_int()
    try:
        if not (
            crypto.EVP_CipherInit_ex(context, cipher, None, key, None, int(encrypt))
            and crypto.EVP_CIPHER_CTX_set_padding(context, 0)
            and crypto.EVP_CipherUpdate(context, out, ctypes.byref(size), data, len(data))
        ):
            raise ValueError("OpenSSL cannot perform DES")
    finally:
        crypto.EVP_CIPHER_CTX_free(context)
    return out.raw[: size.value]


def watch(vnc_port: int) -> None:
    """Silent localhost VNC viewer keeping TigerVNC's frame clock above 1 FPS."""
    with open(VNCPASSWD, "rb") as f:
        hidden = f.read(8)
    if len(hidden) < 8:
        raise OSError("VNC password not ready")
    password = des(bytes([23, 82, 107, 6, 35, 78, 88, 7]), hidden, encrypt=False)
    with socket.create_connection(("127.0.0.1", vnc_port)) as conn, conn.makefile("rb") as server:
        def read(size: int) -> bytes:
            data = server.read(size)
            if len(data) < size:
                raise ConnectionError("X server closed the connection")
            return data

        read(12)
        conn.sendall(b"RFB 003.008\n")
        read(read(1)[0])
        conn.sendall(b"\x02")
        conn.sendall(des(password, read(16), encrypt=True))
        if any(read(4)):
            raise ValueError(f"wrong VNC password for port {vnc_port}")
        conn.sendall(b"\x01" + struct.pack(">BxHi", 2, 1, -223))
        with contextlib.suppress(ConnectionError):
            while conn.recv(65536):
                pass


def keep_awake(vnc_port: int) -> None:
    for tries in itertools.count():
        try:
            watch(vnc_port)
            return
        except OSError as e:
            if tries == 20:
                print(
                    f"port {vnc_port}: {e}, screen will throttle without a viewer",
                    file=sys.stderr,
                    flush=True,
                )
                return
        except ValueError as e:
            print(f"{e}, screen will throttle without a viewer", file=sys.stderr, flush=True)
            return
        time.sleep(0.5)


def name(pid: int) -> str:
    with open(f"/proc/{pid}/comm", errors="replace") as f:
        return f.read().strip()


def stat(pid: int) -> tuple[int, str]:
    with open(f"/proc/{pid}/stat", errors="replace") as f:
        fields = f.read().rsplit(")", 1)[1].split()
    return int(fields[1]), fields[19]


def on_display(n: int, key: str = "", kept: bool = False) -> dict[int, str]:
    want = (f"\0DISPLAY={display(n)}\0".encode(), f"\0DISPLAY={display(n)}.0\0".encode())
    mark = (
        (
            f"\0CLAUDE_CODE_SESSION_ID={key}\0".encode(),
            f"\0CODEX_THREAD_ID={key}\0".encode(),
            f"\0T3CODE_THREAD_ID={key}\0".encode(),
        )
        if key
        else ()
    )
    envs: dict[int, bytes] = {}
    for pid in map(int, filter(str.isdigit, os.listdir("/proc"))):
        try:
            if pid != os.getpid() and os.stat(f"/proc/{pid}").st_uid == os.getuid():
                with open(f"/proc/{pid}/environ", "rb") as f:
                    envs[pid] = b"\0" + f.read() + b"\0"
        except OSError:
            continue
    found = {}
    for pid, env in envs.items():
        if not any(item in env for item in want):
            continue
        try:
            with open(f"/proc/{pid}/cgroup") as f:
                if f"/virtual-space-{n}.slice/" in f.read():
                    continue
            agent = pid
            try:
                while agent in envs and name(agent) not in AGENTS:
                    agent = stat(agent)[0]
            except OSError:
                agent = 0
            if not kept and (
                name(pid) in (TMUX, "timeout")
                or any(item in envs.get(agent, b"") for item in want)
            ):
                continue
            parent, found[pid] = stat(pid)
            while (
                mark
                and any(item in envs.get(parent, b"") for item in mark)
                and name(parent) not in AGENTS | {TMUX}
            ):
                grand, started = stat(parent)
                if name(parent) != "timeout":
                    found[parent] = started
                parent = grand
        except OSError:
            continue
    return found


def signal_if_same(pid: int, started: str, sig: int) -> None:
    try:
        fd = os.pidfd_open(pid)
    except OSError:
        return
    try:
        with open(f"/proc/{pid}/stat", errors="replace") as f:
            if f.read().rsplit(")", 1)[1].split()[19] == started:
                signal.pidfd_send_signal(fd, sig)
    except OSError:
        pass
    finally:
        os.close(fd)


def sweep(n: int, key: str = "") -> None:
    deadline = time.monotonic() + 3
    seen: dict[int, str] = {}
    while procs := on_display(n, key):
        new = {p: t for p, t in procs.items() if seen.get(p) != t}
        if new:
            print(f"space {n}: stopping {sorted(new)}", file=sys.stderr, flush=True)
            for pid, started in new.items():
                signal_if_same(pid, started, signal.SIGTERM)
            seen.update(new)
        if time.monotonic() > deadline:
            for _ in range(2):
                for pid, started in on_display(n, key).items():
                    signal_if_same(pid, started, signal.SIGKILL)
                time.sleep(0.1)
            return
        time.sleep(0.1)


def listens(n: int) -> bool:
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            probe.bind(("127.0.0.1", port(n)))
        except OSError:
            return True
    return False


def x_runs(n: int) -> bool:
    return listens(n) and os.path.exists(x_socket(n))


def x_file_blocks(path: str) -> bool:
    try:
        st = os.lstat(path)
        if S_ISSOCK(st.st_mode) and st.st_uid == os.getuid():
            with socket.socket(socket.AF_UNIX) as probe:
                probe.settimeout(2)
                probe.connect(path)
    except FileNotFoundError:
        return False
    except ConnectionRefusedError:
        with contextlib.suppress(OSError):
            os.remove(path)
        return os.path.lexists(path)
    except OSError:
        pass
    return True


def taken(n: int) -> bool:
    path = x_socket(n)
    if listens(n) or on_display(n, kept=True):
        return True
    with socket.socket(socket.AF_UNIX) as probe:
        if sys.platform == "linux":
            try:
                probe.bind("\0" + path)
            except OSError as e:
                if e.errno == errno.EADDRINUSE:
                    return True
                raise
        if x_file_blocks(path):
            return True
    shutil.rmtree(f"{CACHE_DIR}/spaces/{n}", ignore_errors=True)
    return os.path.exists(f"{CACHE_DIR}/spaces/{n}")


@functools.lru_cache(maxsize=1)
def xvnc_supports_rendernode() -> bool:
    try:
        res = subprocess.run(
            ["Xvnc", "-help"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
    except Exception:
        return False
    return "-rendernode" in (res.stdout + res.stderr)


class Spaces:
    def __init__(self) -> None:
        self.live: dict[int, str] = {}
        self.free = dict.fromkeys(range(1, MAX + 1))
        self.keys: dict[int, str] = {}
        self.lock = threading.Lock()
        self.changed = threading.Event()
        self.waiting: dict[int, threading.Event] = {}

    def create(self, label: str, key: str = "") -> int:
        with self.lock:
            n = next((n for n in self.free if not taken(n)), None)
            if n is None:
                raise RuntimeError(f"all {MAX} spaces are in use")
            del self.free[n]
            self.live[n] = label
        try:
            self.start(n, key)
        except Exception:
            self.destroy(n)
            raise
        self.changed.set()
        return n

    def start(self, n: int, key: str) -> None:
        ensure_vnc_password()
        folder = f"{CACHE_DIR}/spaces/{n}"
        os.makedirs(folder, mode=0o700)
        os.makedirs(f"{folder}/chrome/Default")
        with open(f"{folder}/chrome/Default/Preferences", "w") as f:
            json.dump({"download": {"default_directory": f"{HOME}/Downloads/screen-{n}"}}, f)
        gpu = sorted(glob.glob("/dev/dri/renderD*"))[:1] if xvnc_supports_rendernode() else []
        x_unit = f"virtual-space-{n}-x-{os.urandom(4).hex()}.service"
        in_space(
            n,
            "Xvnc",
            display(n),
            "-geometry",
            "1440x900",
            "-depth",
            "24",
            "-localhost",
            "-rfbport",
            str(port(n)),
            "-SecurityTypes",
            "VncAuth",
            "-PasswordFile",
            VNCPASSWD,
            "-AlwaysShared",
            "-AcceptSetDesktopSize=0",
            "-desktop",
            f"{os.uname().nodename} space {n}",
            *(["-rendernode", gpu[0]] if gpu else []),
            options=(f"--unit={x_unit}",),
        )
        for i in range(100):
            if os.path.exists(x_socket(n)):
                break
            if i >= 5 and i % 5 == 0:
                failed = subprocess.run(
                    ["systemctl", "--user", "is-failed", "--quiet", x_unit],
                    check=False,
                )
                if failed.returncode == 0:
                    break
            time.sleep(0.1)
        if not os.path.exists(x_socket(n)):
            raise RuntimeError(f"Xvnc failed to start display {display(n)}")
        threading.Thread(target=keep_awake, args=(port(n),), daemon=True).start()
        after_x = (f"--property=After={x_unit}",)
        ob_args = ["openbox", *(["--config-file", OPENBOX_RC] if OPENBOX_RC else [])]
        in_space(n, *ob_args, options=after_x)
        if re.fullmatch(r"[A-Za-z0-9-]{1,64}", key):
            with self.lock:
                self.keys[n] = key
                os.makedirs(BY_KEY, mode=0o700, exist_ok=True)
                with open(f"{BY_KEY}/.{key}", "w") as f:
                    f.write(display(n) + "\n")
                os.replace(f"{BY_KEY}/.{key}", f"{BY_KEY}/{key}")

    def keep_shared(self) -> None:
        if not SHARE_TAILSCALE:
            return
        pause, failed = 1, {}
        while True:
            self.changed.clear()
            errors = {}
            try:
                self.share(errors)
            except FileNotFoundError:
                pass
            except Exception as e:
                errors["all"] = e
            before, failed = failed, {}
            for what, e in errors.items():
                failed[what] = [type(e).__name__, *getattr(e, "cmd", [])]
                if failed[what] != before.get(what):
                    print(f"Tailscale forwards, {what}:", *failed[what], file=sys.stderr, flush=True)
                    pause = 1
            woken = self.changed.wait(pause if failed else None)
            pause = 1 if woken else min(2 * pause, 60)

    def share(self, errors: dict[str, Exception]) -> None:
        records = f"{STATE_DIR}/forwards"
        ports = None
        for n in range(1, MAX + 1):
            record = f"{records}/{port(n)}"
            if n not in self.live and not os.path.exists(record):
                continue
            if ports is None:
                ports = forwards()
            forward = ports.get(str(port(n)))
            same = forward == {"TCPForward": f"localhost:{port(n)}"}
            try:
                if n in self.live and forward is None:
                    ports = None
                    os.makedirs(records, exist_ok=True)
                    with open(record, "w") as f:
                        os.fsync(f.fileno())
                    tailscale("serve", "--bg", "--tcp", str(port(n)), f"tcp://localhost:{port(n)}")
                elif os.path.exists(record) and not (n in self.live and same):
                    ports = None
                    if same:
                        tailscale("serve", f"--tcp={port(n)}", "off")
                    os.remove(record)
            except Exception as e:
                errors[f"space {n}"] = e
                if forward is None and not isinstance(e, subprocess.TimeoutExpired):
                    with contextlib.suppress(OSError):
                        os.remove(record)

    def destroy(self, n: int) -> None:
        key = self.keys.pop(n, "")
        if key:
            with self.lock, contextlib.suppress(FileNotFoundError), open(f"{BY_KEY}/{key}") as f:
                if f.read() == f"{display(n)}\n":
                    os.remove(f.name)
        sweep(n, key)
        subprocess.run(
            ["systemctl", "--user", "stop", f"virtual-space-{n}.slice"],
            capture_output=True,
        )
        shutil.rmtree(f"{CACHE_DIR}/spaces/{n}", ignore_errors=True)
        if os.path.exists(x_socket(n)):
            os.remove(x_socket(n))
        with self.lock:
            self.live.pop(n, None)
            self.free[n] = None
        self.changed.set()

    def release(self, n: int) -> None:
        with contextlib.suppress(OSError):
            if n in self.keys and x_runs(n) and not self.wait(n, f"{BY_KEY}/{self.keys[n]}"):
                return
        self.destroy(n)

    def wait(self, n: int, path: str) -> bool:
        with self.lock:
            with open(f"{path}.{n}", "w") as f:
                f.write(display(n) + "\n")
            with contextlib.suppress(FileNotFoundError), open(path) as f:
                if f.read() == f"{display(n)}\n":
                    os.remove(path)
            wait = self.waiting[n] = threading.Event()
            for oldest in list(self.waiting.values())[:-KEEP_MAX]:
                oldest.set()
        wait.wait(KEEP)
        with self.lock:
            if self.waiting.get(n) is not wait:
                return False
            del self.waiting[n]
            os.remove(f"{path}.{n}")
        return True

    def take_back(self, key: str) -> int | None:
        with self.lock:
            for n, wait in reversed(list(self.waiting.items())):
                if self.keys[n] == key and x_runs(n):
                    os.replace(f"{BY_KEY}/{key}.{n}", f"{BY_KEY}/{key}")
                    del self.waiting[n]
                    wait.set()
                    return n
                if self.keys[n] == key:
                    wait.set()
        return None


SPACES = Spaces()


class Session(socketserver.StreamRequestHandler):
    def handle(self) -> None:
        n = None
        try:
            for line in self.rfile:
                req = json.loads(line)
                try:
                    if req["op"] == "create" and n is None:
                        key = req.get("key", "")
                        n = SPACES.take_back(key) or SPACES.create(req.get("label", "agent"), key)
                        reply = {"n": n, "display": display(n), "port": port(n)}
                    elif req["op"] == "run" and n is not None:
                        in_space(n, *req["argv"], cwd=req.get("cwd"), unit=req.get("unit"))
                        reply = {"ok": True}
                    elif req["op"] == "list":
                        reply = {"spaces": {str(k): v for k, v in sorted(SPACES.live.items())}}
                    else:
                        reply = {"error": f"bad request {req['op']}"}
                except Exception as e:
                    reply = {"error": str(e)}
                self.wfile.write((json.dumps(reply) + "\n").encode())
        finally:
            if n is not None:
                SPACES.release(n)


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


def own_dir() -> None:
    try:
        st = os.lstat(DIR)
    except FileNotFoundError:
        sys.exit(f"no {DIR}: virtual-spaced is not running")
    if not S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
        sys.exit(f"{DIR} does not belong to this user (owned by UID {st.st_uid})")


def daemon() -> None:
    ensure_vnc_password()
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    own_dir()
    os.chmod(DIR, 0o700)
    for path in glob.glob(f"{BY_KEY}/*"):
        with open(path) as f:
            old = re.fullmatch(r":1(\d\d)", f.read().strip())
        if old:
            sweep(int(old[1]), os.path.basename(path).partition(".")[0])
        os.remove(path)
    subprocess.run(["systemctl", "--user", "stop", "virtual-space-*.slice"], capture_output=True)
    shutil.rmtree(f"{CACHE_DIR}/spaces", ignore_errors=True)
    if os.path.exists(SOCK):
        os.remove(SOCK)
    threading.Thread(target=SPACES.keep_shared, daemon=True).start()
    with Server(SOCK, Session) as server:
        os.chmod(SOCK, 0o600)
        server.serve_forever()


def request(conn: socket.socket, msg: dict) -> dict:
    conn.sendall((json.dumps(msg) + "\n").encode())
    return json.loads(conn.makefile().readline())


def connect() -> socket.socket:
    own_dir()
    conn = socket.socket(socket.AF_UNIX)
    conn.connect(SOCK)
    return conn


def live() -> dict[str, str]:
    with connect() as conn:
        return request(conn, {"op": "list"})["spaces"]


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "daemon":
        daemon()
    elif cmd == "list":
        for n, label in live().items():
            print(f"{n}\t{display(int(n))}\t{port(int(n))}\t{label}")
    elif cmd == "view":
        n = int(sys.argv[2])
        os.execvp(
            "vncviewer",
            [
                "vncviewer",
                "-FullScreen",
                "-ViewOnly",
                "-PasswordFile",
                VNCPASSWD,
                f"localhost::{port(n)}",
            ],
        )
    elif cmd == "hold":
        with connect() as conn:
            reply = request(conn, {"op": "create", "label": "manual test"})
            if "error" in reply:
                sys.exit(reply["error"])
            print(reply)
            try:
                input("Holding the space. Press Enter or Ctrl+C to destroy it. ")
            except EOFError:
                sys.exit("virtual-space hold: standard input closed")
            except KeyboardInterrupt:
                sys.exit(130)
    elif cmd in ("-h", "--help"):
        print(__doc__)
    else:
        print(__doc__.split("\n\n")[-1], file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
