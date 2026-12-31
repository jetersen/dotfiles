#!/usr/bin/env python3
"""Desktop MCP server for per-agent isolated virtual X11 spaces.

Adapted from pingdotgg/t3os (MIT License).
"""

import base64
import glob
import json
import os
import re
import shutil
import socket
import stat
import subprocess
import sys
import threading
import time

SHARED_DISPLAY = os.environ.get("VIRTUAL_SPACES_DISPLAY")
SPACES = "/tmp/virtual-spaces"
CACHE_DIR = os.path.expanduser("~/.cache/virtual-spaces")
BUTTONS = {"left": "1", "middle": "2", "right": "3"}
SCROLL = {"up": "4", "down": "5", "left": "6", "right": "7"}
KEYS_WAIT = 0.2
TYPING_MARK = "0x10005433"

SCREENS = """You get a private screen for this session. The desktop tools show it and
control it. It starts at your first desktop tool call. Call screen_info before
you start a GUI app from the shell. Wait for its reply. Shells start headless
and should then use the private DISPLAY. To keep a GUI app open after its shell
command ends, start it with `setsid -f` or the launch tool. The screen and its
apps stop 30 minutes after the session ends."""

SHARED = """Your desktop tools use the shared screen DISPLAY={d}. Other sessions and
people can use it too."""

space: dict = {}
lock = threading.Lock()
input_lock = threading.Lock()
notices: list[str] = []
session = {
    "key": os.environ.get("CLAUDE_CODE_SESSION_ID")
    or os.environ.get("CODEX_THREAD_ID")
    or os.environ.get("T3CODE_THREAD_ID")
    or ""
}
calling = threading.local()
cancelled: set = set()


class Image:
    def __init__(self, data: bytes) -> None:
        self.data = data


def resolve_browser() -> str:
    explicit = os.environ.get("VIRTUAL_SPACES_BROWSER", "").strip()
    if explicit:
        return explicit
    for candidate in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser"):
        found = shutil.which(candidate)
        if found:
            return found
    playwright_bins = sorted(
        glob.glob(os.path.expanduser("~/.cache/ms-playwright/chromium-*/chrome-linux*/chrome")),
        reverse=True,
    )
    for candidate in playwright_bins:
        if os.access(candidate, os.X_OK):
            return candidate
    raise RuntimeError(
        "No Chromium/Chrome binary found on PATH or ~/.cache/ms-playwright (set VIRTUAL_SPACES_BROWSER)"
    )


def daemon(msg: dict, retry: bool = True) -> dict:
    if "conn" not in space:
        try:
            owner = os.lstat(SPACES)
        except OSError:
            owner = None
        if owner and (not stat.S_ISDIR(owner.st_mode) or owner.st_uid != os.getuid()):
            raise RuntimeError(
                f"{SPACES} does not belong to this user (owned by UID {owner.st_uid})"
            )
        conn = socket.socket(socket.AF_UNIX)
        try:
            conn.connect(f"{SPACES}/ctl.sock")
        except OSError as error:
            conn.close()
            raise RuntimeError(
                f"virtual-spaced does not answer ({error}). Check `systemctl --user status virtual-spaced`."
            ) from None
        space["conn"], space["io"] = conn, conn.makefile()
    try:
        space["conn"].sendall((json.dumps(msg) + "\n").encode())
        line = space["io"].readline()
        if not line:
            raise ConnectionError("virtual-spaced closed the connection")
    except OSError:
        drop()
        if msg["op"] != "create" or not retry:
            raise RuntimeError(
                "this session lost its screen because virtual-spaced restarted. Call screen_info for a new screen."
            )
        return daemon(msg, retry=False)
    reply = json.loads(line)
    if "error" in reply:
        raise RuntimeError(reply["error"])
    return reply


def drop() -> None:
    if "conn" in space:
        space["io"].close()
        space["conn"].close()
    space.clear()


def owned() -> bool:
    try:
        return space["conn"].recv(1, socket.MSG_PEEK | socket.MSG_DONTWAIT) != b""
    except BlockingIOError:
        return True
    except OSError:
        return False


def answers(path: str) -> bool:
    with socket.socket(socket.AF_UNIX) as probe:
        probe.settimeout(2)
        try:
            probe.connect(path)
        except OSError:
            return False
    return True


def folder() -> str:
    try:
        return os.getcwd()
    except FileNotFoundError:
        path = os.readlink("/proc/self/cwd").removesuffix(" (deleted)")
        return path if os.path.isdir(path) else "/"


def display() -> str:
    if SHARED_DISPLAY:
        return SHARED_DISPLAY
    with lock:
        old = space.get("display")
        if old and (not owned() or not answers(f"/tmp/.X11-unix/X{100 + space['n']}")):
            drop()
            session["lost_screen"] = True
        if "display" not in space:
            with open(f"/proc/{os.getppid()}/comm", errors="replace") as f:
                agent = f.read().strip()
            space.update(
                daemon(
                    {
                        "op": "create",
                        "key": session["key"],
                        "label": f"{agent.capitalize()} · {os.path.basename(folder()) or '/'}",
                    }
                )
            )
            if session.pop("lost_screen", False):
                notices.append(
                    f"Your old screen is gone. You now have a new empty screen, "
                    f"DISPLAY={space['display']}. Downloads go to ~/Downloads/screen-{space['n']}/."
                )
        if hasattr(calling, "typing"):
            if calling.typing not in (None, space["conn"]):
                raise RuntimeError("The screen was replaced while typing.")
            calling.typing = space["conn"]
        return space["display"]


def current() -> dict:
    display()
    with lock:
        return dict(space)


def told(text: str = "ok") -> str:
    with lock:
        extra = notices[:]
        notices.clear()
    return "\n".join([text, *extra])


def run(*args: str, timeout: float = 30) -> bytes:
    out = subprocess.run(
        args, env={**os.environ, "DISPLAY": display()}, capture_output=True, timeout=timeout
    )
    if out.returncode != 0:
        raise RuntimeError(out.stderr.decode(errors="replace").strip() or f"{args[0]} failed")
    if args[:2] == ("xdotool", "key") and b"No such key name" in out.stderr:
        warnings = dict.fromkeys(out.stderr.decode(errors="replace").splitlines())
        raise RuntimeError(told("\n".join(warnings) + "\nOther keys may have been pressed."))
    return out.stdout


def spawn(args: list[str]) -> str:
    if SHARED_DISPLAY:
        subprocess.Popen(
            args,
            env={**os.environ, "DISPLAY": SHARED_DISPLAY},
            cwd=folder(),
            start_new_session=True,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return ""
    display()
    with lock:
        unit = f"virtual-space-{space['n']}-{os.urandom(4).hex()}.service"
        daemon({"op": "run", "argv": args, "cwd": folder(), "unit": unit})
    return unit


def xprop(d: str, *args: str) -> str | None:
    out = subprocess.run(
        ["xprop", *args], env={**os.environ, "DISPLAY": d}, capture_output=True, text=True, timeout=10
    )
    return out.stdout if out.returncode == 0 else None


def app_windows(d: str, first_only: bool = False) -> list[str] | None:
    env = {**os.environ, "DISPLAY": d}
    out = xprop(d, "-root", "_NET_CLIENT_LIST")
    if out is None:
        raise RuntimeError(f"cannot read windows on {d}")
    if "window id" not in out:
        return None
    rows = []
    for wid in re.findall(r"0x[0-9a-f]+", out.split("#", 1)[1]):
        kind = xprop(d, "-id", wid, "_NET_WM_WINDOW_TYPE")
        if kind is None or "_NET_WM_WINDOW_TYPE_DOCK" in kind:
            continue
        if first_only:
            return [wid]
        name = subprocess.run(
            ["xdotool", "getwindowname", wid],
            env=env,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        geo = subprocess.run(
            ["xwininfo", "-id", wid],
            env=env,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        if name.returncode != 0 or geo.returncode != 0:
            continue
        place = re.findall(r"^  (?:Absolute upper-left [XY]|Width|Height): +(-?\d+)$", geo.stdout, re.M)
        if len(place) >= 4:
            title = " ".join(name.stdout.strip().splitlines())
            rows.append(f"{wid} {' '.join(place[-4:])} {title}")
    return rows


TOOLS: dict = {}


def tool(fn):
    types = {int: "integer", float: "number", str: "string"}
    params = fn.__code__.co_varnames[: fn.__code__.co_argcount]
    required = len(params) - len(fn.__defaults__ or ())
    TOOLS[fn.__name__] = (
        fn,
        {
            "name": fn.__name__,
            "description": "\n".join(line.strip() for line in (fn.__doc__ or "").splitlines()),
            "inputSchema": {
                "type": "object",
                "properties": {name: {"type": types[fn.__annotations__[name]]} for name in params},
                "required": list(params[:required]),
            },
        },
    )
    return fn


def check_screen(d: str, kind: str) -> None:
    try:
        probe = subprocess.run(["xdpyinfo", "-display", d], capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"{kind.capitalize()} screen {d} did not answer X11 within 30 seconds.") from None
    if probe.returncode:
        raise RuntimeError(f"Cannot connect to {kind} screen {d}.")


def tailnet_host(port: int) -> str:
    deadline = time.monotonic() + 1
    while True:
        try:
            status = subprocess.check_output(
                ["tailscale", "serve", "status", "--json"],
                stderr=subprocess.DEVNULL,
                timeout=max(0.1, deadline - time.monotonic()),
            )
            forward = ((json.loads(status) or {}).get("TCP") or {}).get(str(port))
            if forward == {"TCPForward": f"localhost:{port}"}:
                info = subprocess.check_output(
                    ["tailscale", "status", "--json", "--peers=false"],
                    stderr=subprocess.DEVNULL,
                    timeout=max(0.1, deadline - time.monotonic()),
                )
                node = json.loads(info)
                if node.get("BackendState") != "Running":
                    return ""
                return node.get("Self", {}).get("DNSName", "").partition(".")[0]
        except (OSError, subprocess.SubprocessError, ValueError, AttributeError):
            return ""
        if forward or time.monotonic() + 0.1 > deadline:
            return ""
        time.sleep(0.1)


@tool
def screen_info() -> str:
    """Get the screen for this session. Call this before you start a GUI app."""
    if SHARED_DISPLAY:
        check_screen(SHARED_DISPLAY, "shared")
        return f"Shared screen DISPLAY={SHARED_DISPLAY}."
    s = current()
    d, port = s["display"], s["port"]
    check_screen(d, "private")
    if host := tailnet_host(port):
        watch = f"To watch: vnc://{host}:{port} on the tailnet (or SSH tunnel to port {port})"
    else:
        host = os.uname().nodename
        watch = (
            f"To watch via SSH tunnel: `ssh -o ExitOnForwardFailure=yes -L {port}:localhost:{port} {host}`, "
            f"then `vnc://localhost:{port}`"
        )
    return told(
        f"Private screen: space {s['n']}, DISPLAY={d}. Prefix GUI commands with DISPLAY={d}. "
        f"{watch}. Password is in ~/.config/virtual-spaces/vnc-password. "
        f"The screen stops 30 minutes after this session ends. "
        f"Chrome saves downloads in ~/Downloads/screen-{s['n']}/."
    )


@tool
def screenshot():
    """Take a screenshot of the full screen (1440x900)."""
    s = None if SHARED_DISPLAY else current()
    image = Image(run("import", "-window", "root", "-define", "png:compression-level=1", "png:-"))
    if s is None:
        return image
    d = s["display"]
    hint = ""
    try:
        if not app_windows(d, first_only=True):
            hint = f"No app windows on this screen ({d}) yet. Check that the app started with DISPLAY={d}."
    except Exception:
        pass
    if current() != s:
        raise RuntimeError(told("The screen was replaced during the screenshot. Take a new screenshot."))
    note = told(hint).strip()
    return [image, note] if note else image


def check_stop(done: str) -> None:
    if getattr(calling, "id", None) in cancelled:
        raise RuntimeError(f"Stopped. {done}")


def mouse(x: int, y: int, *args: str, wait_for: str = "") -> str:
    with input_lock:
        check_stop("The mouse did nothing.")
        run("xdotool", "mousemove", str(x), str(y), *args)
        if wait_for:
            try:
                run(
                    sys.executable,
                    "-IS",
                    os.path.join(os.path.dirname(__file__), "wait_button.py"),
                    wait_for,
                    timeout=15,
                )
            except subprocess.TimeoutExpired:
                raise RuntimeError("Mouse release did not arrive within 15 seconds.") from None
    return told()


@tool
def click(x: int, y: int, button: str = "left", count: int = 1) -> str:
    """Move the mouse to (x, y) and click. button: left, middle, or right."""
    number = BUTTONS[button]
    return mouse(x, y, "click", "--repeat", str(count), number, wait_for=number)


@tool
def move(x: int, y: int) -> str:
    """Move the mouse to (x, y) with no click."""
    return mouse(x, y)


@tool
def drag(x1: int, y1: int, x2: int, y2: int) -> str:
    """Drag with the left button from (x1, y1) to (x2, y2)."""
    if x1 < 0 or x2 < 0:
        raise ValueError("drag needs non-negative x coordinates")
    end = [
        arg
        for x in (abs(x2 - 2), abs(x2 - 1), x2)
        for arg in ("mousemove", str(x), str(y2), "sleep", "0.02")
    ]
    return mouse(
        x1,
        y1,
        "mousedown",
        "1",
        "sleep",
        "0.02",
        "mousemove",
        str((x1 + x2) // 2),
        str((y1 + y2) // 2),
        "sleep",
        "0.02",
        *end,
        "mouseup",
        "1",
        wait_for="1",
    )


def type_keys(text: str) -> None:
    while text:
        check_stop("Only a part of the text was typed.")
        end = 1 if text[0] == "\r" else len(text[:100].split("\r")[0])
        run("xdotool", "type", "--delay", "12", "--", text[:end], timeout=33)
        text = text[end:]


def set_keys(codes: list[str], names: list[str]) -> None:
    run("xmodmap", *[a for code, name in zip(codes, names) for a in ("-e", f"keycode {code} = {name}")])


def type_with_spare_keys(text: str) -> None:
    keymap = run("xmodmap", "-pke").decode()
    borrowed = re.findall(rf"^keycode +(\d+) = (?:\S+ ){{4}}{TYPING_MARK}$", keymap, re.M)
    spare = borrowed + re.findall(r"^keycode +(\d+) =\s*$", keymap, re.M)
    if not spare:
        raise RuntimeError("this screen has no spare keys for characters outside ASCII")
    used = len(borrowed)
    try:
        while text:
            extra = list(dict.fromkeys(c for c in text if c > "\x9f"))
            end = text.index(extra[len(spare)]) if len(extra) > len(spare) else len(text)
            used = max(used, min(len(extra), len(spare)))
            set_keys(
                spare,
                [f"U{ord(c):04X} NoSymbol NoSymbol NoSymbol {TYPING_MARK}" for c in extra[: len(spare)]],
            )
            time.sleep(KEYS_WAIT)
            try:
                type_keys(text[:end])
            finally:
                time.sleep(KEYS_WAIT)
            text = text[end:]
    finally:
        set_keys(spare, [""] * used)


@tool
def type_text(text: str) -> str:
    """Type text into the focused window. Line breaks press Return."""
    text = text.replace("\r\n", "\n").replace("\n", "\r")
    with input_lock:
        check_stop("No text was typed.")
        calling.typing = None
        try:
            if text.isascii() or SHARED_DISPLAY:
                type_keys(text)
            else:
                type_with_spare_keys(text)
        finally:
            del calling.typing
    return told()


def without_alt(keys: str) -> str:
    names = r"\b(?:F\d+|KP_(?:Add|Divide|Multiply|Subtract))\b"
    if not re.search(names, keys):
        return keys
    keymap = run("xmodmap", "-pke").decode()

    def keycode(name: re.Match) -> str:
        found = re.search(rf"^keycode +(\d+) = {name[0]}\b", keymap, re.M)
        return found[1] if found else name[0]

    return re.sub(names, keycode, keys)


@tool
def key(keys: str) -> str:
    """Press keys using xdotool syntax (e.g. 'Return', 'ctrl+l', 'alt+Tab')."""
    with input_lock:
        check_stop("No key was pressed.")
        run("xdotool", "key", "--", *without_alt(keys).split())
    return told()


@tool
def scroll(x: int, y: int, direction: str = "down", amount: int = 3) -> str:
    """Scroll at (x, y). direction: up, down, left, or right."""
    return mouse(x, y, "click", "--repeat", str(amount), SCROLL[direction])


@tool
def windows() -> str:
    """List top-level app windows on this screen (id x y width height title)."""
    rows = app_windows(display())
    if rows is None:
        return told("no windows yet. The screen is still starting.")
    return told("\n".join(rows) or "no windows")


@tool
def open_url(url: str) -> str:
    """Open a URL in a new Chromium/Chrome window on this screen."""
    s = {} if SHARED_DISPLAY else current()
    browser = resolve_browser()
    profile = [f"--user-data-dir={CACHE_DIR}/spaces/{s['n']}/chrome"] if s else []
    spawn(
        [
            browser,
            "--force-dark-mode",
            "--ozone-platform=x11",
            "--password-store=basic",
            "--no-first-run",
            "--no-default-browser-check",
            *profile,
            "--new-window",
            url,
        ]
    )
    downloads = f" Downloads go to ~/Downloads/screen-{s['n']}/." if s else ""
    return told("opened. Wait for it to load, then take a screenshot." + downloads)


@tool
def launch(command: str) -> str:
    """Start a GUI program on this screen inside its isolated systemd slice."""
    unit = spawn(["bash", "-lc", command])
    return told(f"started. Read output with: journalctl --user -u {unit}" if unit else "started")


@tool
def wait(seconds: float = 1.0) -> str:
    """Wait up to 30 seconds while a page or app loads."""
    time.sleep(min(seconds, 30))
    return told()


out_lock = threading.Lock()


def send(msg: dict) -> None:
    with out_lock:
        sys.stdout.write(json.dumps(msg) + "\n")
        sys.stdout.flush()


def content(result) -> list[dict]:
    items = result if isinstance(result, list) else [result]
    return [
        {"type": "image", "data": base64.b64encode(i.data).decode(), "mimeType": "image/png"}
        if isinstance(i, Image)
        else {"type": "text", "text": str(i)}
        for i in items
    ]


def call(rid, params: dict) -> None:
    calling.id = rid
    key = (params.get("_meta") or {}).get("threadId")
    if key and not session["key"]:
        session["key"] = re.sub(r"[^A-Za-z0-9-]", "", str(key))[:64]
    try:
        fn = TOOLS[params["name"]][0]
        result = {"content": content(fn(**(params.get("arguments") or {})))}
    except Exception as e:
        result = {"content": [{"type": "text", "text": f"{type(e).__name__}: {e}"}], "isError": True}
    send({"jsonrpc": "2.0", "id": rid, "result": result})


def serve() -> None:
    for line in sys.stdin:
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        rid, method, params = msg.get("id"), msg.get("method"), msg.get("params") or {}
        if method == "notifications/cancelled":
            cancelled.add(params.get("requestId"))
        if rid is None or method is None:
            continue
        if method == "tools/call":
            threading.Thread(target=call, args=(rid, params), daemon=True).start()
            continue
        if method == "initialize":
            result = {
                "protocolVersion": params.get("protocolVersion", "2025-06-18"),
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "desktop", "version": "1"},
                "instructions": SHARED.format(d=SHARED_DISPLAY) if SHARED_DISPLAY else SCREENS,
            }
        elif method == "tools/list":
            result = {"tools": [schema for _, schema in TOOLS.values()]}
        elif method == "ping":
            result = {}
        else:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": f"no method {method}"}})
            continue
        send({"jsonrpc": "2.0", "id": rid, "result": result})


if __name__ == "__main__":
    serve()
