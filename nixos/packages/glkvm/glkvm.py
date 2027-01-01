#!/usr/bin/env python3
"""CLI for controlling a GL.iNet Comet / PiKVM-compatible GLKVM over HTTPS."""

from __future__ import annotations

import argparse
import http.client
import json
import os
import shutil
import ssl
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path
from typing import Any

DEFAULT_HOST = "https://glkvm.jetersen.dev"
DEFAULT_SCHEMA = Path.home() / "git" / "homelab" / ".env.schema"

KEY_ALIASES: dict[str, str] = {
    "ctrl": "ControlLeft",
    "control": "ControlLeft",
    "lctrl": "ControlLeft",
    "rctrl": "ControlRight",
    "alt": "AltLeft",
    "lalt": "AltLeft",
    "ralt": "AltRight",
    "shift": "ShiftLeft",
    "lshift": "ShiftLeft",
    "rshift": "ShiftRight",
    "super": "MetaLeft",
    "meta": "MetaLeft",
    "win": "MetaLeft",
    "cmd": "MetaLeft",
    "del": "Delete",
    "delete": "Delete",
    "esc": "Escape",
    "escape": "Escape",
    "enter": "Enter",
    "return": "Enter",
    "tab": "Tab",
    "space": "Space",
    "bs": "Backspace",
    "backspace": "Backspace",
    "up": "ArrowUp",
    "down": "ArrowDown",
    "left": "ArrowLeft",
    "right": "ArrowRight",
    "home": "Home",
    "end": "End",
    "pgup": "PageUp",
    "pageup": "PageUp",
    "pgdn": "PageDown",
    "pagedown": "PageDown",
    "ins": "Insert",
    "insert": "Insert",
    "sysrq": "PrintScreen",
    "prtsc": "PrintScreen",
    "printscreen": "PrintScreen",
}


def normalize_key(name: str) -> str:
    low = name.strip().lower()
    if low in KEY_ALIASES:
        return KEY_ALIASES[low]
    if len(low) == 1 and "a" <= low <= "z":
        return f"Key{low.upper()}"
    if len(low) == 1 and "0" <= low <= "9":
        return f"Digit{low}"
    if low.startswith("f") and low[1:].isdigit():
        num = int(low[1:])
        if 1 <= num <= 24:
            return f"F{num}"
    return name.strip()


def parse_combo(spec: str) -> list[str]:
    parts = [p.strip() for p in spec.split("+") if p.strip()]
    if not parts:
        raise ValueError("Empty key combo")
    return [normalize_key(p) for p in parts]


def fmt_bytes(num: int | float) -> str:
    val = float(num)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if abs(val) < 1024.0 or unit == "TiB":
            return f"{val:.1f} {unit}" if unit != "B" else f"{int(val)} B"
        val /= 1024.0
    return f"{num} B"


def ensure_password_or_reexec(args: argparse.Namespace) -> str:
    if args.password_file:
        pw = Path(args.password_file).read_text(encoding="utf-8").strip()
        if not pw:
            raise SystemExit(f"Empty password file: {args.password_file}")
        return pw

    pw = os.environ.get("GLKVM_PASSWORD", "").strip()
    if pw:
        return pw

    if os.environ.get("GLKVM_VARLOCK_REEXEC") == "1":
        raise SystemExit(
            "GLKVM_PASSWORD is not set after varlock lookup; check your schema or pass --password-file."
        )

    schema = Path(args.schema or os.environ.get("GLKVM_VARLOCK_SCHEMA") or DEFAULT_SCHEMA)
    varlock = shutil.which("varlock")
    if varlock and schema.is_file():
        env = dict(os.environ)
        env["GLKVM_VARLOCK_REEXEC"] = "1"
        cmd = [
            varlock,
            "run",
            "-p",
            str(schema),
            "--filter",
            "GLKVM_PASSWORD",
            "--",
            sys.executable,
            *sys.argv,
        ]
        os.execvpe(varlock, cmd, env)

    raise SystemExit(
        "GLKVM_PASSWORD is not set and varlock schema was not found. "
        f"Expected schema at {schema} or set GLKVM_PASSWORD / --password-file."
    )


class GlkvmClient:
    def __init__(self, base_url: str, insecure: bool = False) -> None:
        if "://" not in base_url:
            base_url = f"https://{base_url}"
        parsed = urllib.parse.urlparse(base_url)
        if parsed.scheme not in ("http", "https") or not parsed.hostname:
            raise ValueError(f"Invalid GLKVM URL: {base_url}")
        self.scheme = parsed.scheme
        self.host = parsed.hostname
        self.port = parsed.port or (443 if self.scheme == "https" else 80)
        self.prefix = parsed.path.rstrip("/")
        self.insecure = insecure
        self.token: str | None = None

    def _connect(self, timeout: float = 15.0) -> http.client.HTTPConnection:
        if self.scheme == "https":
            ctx = (
                ssl._create_unverified_context()
                if self.insecure
                else ssl.create_default_context()
            )
            return http.client.HTTPSConnection(self.host, self.port, context=ctx, timeout=timeout)
        return http.client.HTTPConnection(self.host, self.port, timeout=timeout)

    def _request_raw(
        self,
        method: str,
        path: str,
        body: bytes | None = None,
        content_type: str | None = None,
        timeout: float = 15.0,
    ) -> tuple[int, dict[str, str], bytes]:
        headers: dict[str, str] = {}
        if self.token:
            headers["token"] = self.token
        if content_type:
            headers["Content-Type"] = content_type
        conn = self._connect(timeout=timeout)
        try:
            conn.request(method, f"{self.prefix}{path}", body=body, headers=headers)
            resp = conn.getresponse()
            data = resp.read()
            return resp.status, dict(resp.getheaders()), data
        finally:
            conn.close()

    def request_json(
        self,
        method: str,
        path: str,
        body: bytes | dict[str, Any] | str | None = None,
        content_type: str | None = None,
        timeout: float = 15.0,
    ) -> Any:
        raw_body: bytes | None
        if isinstance(body, dict):
            raw_body = json.dumps(body).encode("utf-8")
            content_type = content_type or "application/json"
        elif isinstance(body, str):
            raw_body = body.encode("utf-8")
            content_type = content_type or "application/x-www-form-urlencoded"
        else:
            raw_body = body
        status, _, data = self._request_raw(method, path, raw_body, content_type, timeout=timeout)
        try:
            payload = json.loads(data.decode("utf-8"))
        except Exception as exc:
            raise RuntimeError(f"GLKVM {method} {path} returned HTTP {status} (non-JSON)") from exc
        if status != 200 or not payload.get("ok"):
            err = payload.get("result", {}).get("error") or f"HTTP {status}"
            raise RuntimeError(f"GLKVM {method} {path} failed: {err}")
        return payload.get("result", {})

    def login(self, password: str, user: str = "admin") -> None:
        form = urllib.parse.urlencode({"user": user, "passwd": password})
        result = self.request_json("POST", "/api/auth/login", body=form)
        token = result.get("token")
        if not token:
            raise RuntimeError("GLKVM login succeeded without returning a token")
        self.token = token

    def snapshot(self) -> bytes:
        status, _, data = self._request_raw("GET", "/api/streamer/snapshot", timeout=20.0)
        if status != 200 or not data:
            raise RuntimeError(f"GLKVM snapshot failed with HTTP {status}")
        return data

    def send_key(self, key: str, state: bool | None = None) -> None:
        params: dict[str, str] = {"key": normalize_key(key)}
        if state is not None:
            params["state"] = "true" if state else "false"
        self.request_json("POST", f"/api/hid/events/send_key?{urllib.parse.urlencode(params)}")

    def send_combo(self, keys: list[str], hold_sec: float = 0.15) -> None:
        for k in keys:
            self.send_key(k, True)
            time.sleep(0.03)
        time.sleep(hold_sec)
        for k in reversed(keys):
            self.send_key(k, False)
            time.sleep(0.03)

    def type_text(self, text: str) -> None:
        self.request_json(
            "POST",
            "/api/hid/print",
            body=text.encode("utf-8"),
            content_type="text/plain",
            timeout=30.0,
        )

    def upload_msd(self, file_path: Path, image_name: str) -> Any:
        size = file_path.stat().st_size
        query = urllib.parse.urlencode({"image": image_name})
        path = f"{self.prefix}/api/msd/write?{query}"
        conn = self._connect(timeout=600.0)
        try:
            conn.putrequest("POST", path)
            if self.token:
                conn.putheader("token", self.token)
            conn.putheader("Content-Type", "application/octet-stream")
            conn.putheader("Content-Length", str(size))
            conn.endheaders()

            sent = 0
            last_report = 0.0
            with file_path.open("rb") as fh:
                while True:
                    chunk = fh.read(1024 * 1024)
                    if not chunk:
                        break
                    conn.send(chunk)
                    sent += len(chunk)
                    now = time.monotonic()
                    if sys.stderr.isatty() and (now - last_report >= 0.5 or sent == size):
                        pct = (sent / size * 100.0) if size else 100.0
                        print(
                            f"\rUploading {image_name}: {fmt_bytes(sent)} / {fmt_bytes(size)} ({pct:.1f}%)",
                            end="",
                            file=sys.stderr,
                            flush=True,
                        )
                        last_report = now
            if sys.stderr.isatty():
                print(file=sys.stderr)

            resp = conn.getresponse()
            raw = resp.read()
            payload = json.loads(raw.decode("utf-8"))
            if resp.status != 200 or not payload.get("ok"):
                err = payload.get("result", {}).get("error") or f"HTTP {resp.status}"
                raise RuntimeError(f"MSD upload failed: {err}")
            return payload.get("result", {})
        finally:
            conn.close()


def mounted_image_name(drive: dict[str, Any]) -> str | None:
    img = drive.get("image")
    if isinstance(img, dict):
        return img.get("name")
    return img if isinstance(img, str) and img else None


def cmd_status(client: GlkvmClient, args: argparse.Namespace) -> None:
    msd = client.request_json("GET", "/api/msd")
    hid = client.request_json("GET", "/api/hid")
    atx = client.request_json("GET", "/api/atx")
    if args.json:
        print(json.dumps({"msd": msd, "hid": hid, "atx": atx}, indent=2))
        return
    drive = msd.get("drive", {})
    parts = msd.get("storage", {}).get("parts", {})
    free_bytes = next(iter(parts.values()), {}).get("free", 0)
    print(f"Host:     {args.host}")
    print(f"HID:      online={hid.get('online')} keyboard={hid.get('keyboard', {}).get('online')} mouse={hid.get('mouse', {}).get('online')}")
    print(f"ATX:      enabled={atx.get('enabled')} power={atx.get('power')}")
    print(
        f"MSD:      connected={drive.get('connected')} image={mounted_image_name(drive) or '-'} "
        f"mode={'cdrom' if drive.get('cdrom') else 'flash'} free={fmt_bytes(free_bytes)}"
    )


def cmd_snap(client: GlkvmClient, args: argparse.Namespace) -> None:
    img = client.snapshot()
    if args.output == "-":
        sys.stdout.buffer.write(img)
        return
    out = Path(args.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(img)
    print(f"Saved {fmt_bytes(len(img))} -> {out}")


def cmd_key(client: GlkvmClient, args: argparse.Namespace) -> None:
    sent = []
    for k in args.keys:
        norm = normalize_key(k)
        client.send_key(norm)
        sent.append(norm)
        time.sleep(args.delay)
    print("Sent:", " ".join(sent))


def cmd_combo(client: GlkvmClient, args: argparse.Namespace) -> None:
    keys = parse_combo(args.combo)
    client.send_combo(keys, hold_sec=args.hold)
    print("Sent combo:", "+".join(keys))


def cmd_spam(client: GlkvmClient, args: argparse.Namespace) -> None:
    norm = normalize_key(args.key)
    end = time.monotonic() + args.seconds
    count = 0
    while time.monotonic() < end:
        client.send_key(norm)
        count += 1
        time.sleep(args.interval)
    print(f"Spammed {norm} x{count} over {args.seconds:.1f}s")


def cmd_type(client: GlkvmClient, args: argparse.Namespace) -> None:
    client.type_text(args.text)
    if args.enter:
        time.sleep(0.1)
        client.send_key("Enter")
    print(f"Typed {len(args.text)} chars" + (" + Enter" if args.enter else ""))


def cmd_msd(client: GlkvmClient, args: argparse.Namespace) -> None:
    sub = args.msd_cmd
    if sub == "list":
        msd = client.request_json("GET", "/api/msd")
        if args.json:
            print(json.dumps(msd, indent=2))
            return
        drive = msd.get("drive", {})
        mounted = mounted_image_name(drive)
        parts = msd.get("storage", {}).get("parts", {})
        part = next(iter(parts.values()), {})
        print(
            f"Mounted:  {mounted or '(none)'} "
            f"(connected={drive.get('connected')}, {'cdrom' if drive.get('cdrom') else 'flash'})"
        )
        print(f"Storage:  {fmt_bytes(part.get('free', 0))} free / {fmt_bytes(part.get('size', 0))} total")
        images = msd.get("storage", {}).get("images", {})
        if not images:
            print("Images:   (none)")
            return
        for name, meta in sorted(images.items()):
            mark = "*" if drive.get("connected") and mounted == name else " "
            print(f"  {mark} {name}  ({fmt_bytes(meta.get('size', 0))})")
    elif sub == "upload":
        path = Path(args.file)
        if not path.is_file():
            raise SystemExit(f"File not found: {path}")
        name = args.name or path.name
        res = client.upload_msd(path, name)
        print(f"Uploaded {name} ({fmt_bytes(res.get('image', {}).get('size', path.stat().st_size))})")
        if args.mount:
            cdrom = 0 if args.flash else 1
            rw = 1 if args.rw else 0
            q = urllib.parse.urlencode({"image": name, "cdrom": cdrom, "rw": rw})
            client.request_json("POST", f"/api/msd/set_params?{q}")
            client.request_json("POST", "/api/msd/set_connected?connected=1")
            print(f"Mounted {name} ({'flash' if args.flash else 'cdrom'})")
    elif sub == "mount":
        cdrom = 0 if args.flash else 1
        rw = 1 if args.rw else 0
        q = urllib.parse.urlencode({"image": args.image, "cdrom": cdrom, "rw": rw})
        client.request_json("POST", f"/api/msd/set_params?{q}")
        client.request_json("POST", "/api/msd/set_connected?connected=1")
        print(f"Mounted {args.image} ({'flash' if args.flash else 'cdrom'})")
    elif sub == "unmount":
        client.request_json("POST", "/api/msd/set_connected?connected=0")
        print("Disconnected virtual media")
    elif sub == "remove":
        q = urllib.parse.urlencode({"image": args.image})
        client.request_json("POST", f"/api/msd/remove?{q}")
        print(f"Removed {args.image}")


def cmd_power(client: GlkvmClient, args: argparse.Namespace) -> None:
    if args.action == "status":
        atx = client.request_json("GET", "/api/atx")
        print(json.dumps(atx, indent=2) if args.json else f"ATX enabled={atx.get('enabled')} power={atx.get('power')}")
        return
    action_map = {"on": "on", "off": "off", "off-hard": "off_hard", "reset": "reset_hard"}
    q = urllib.parse.urlencode({"action": action_map[args.action]})
    client.request_json("POST", f"/api/atx/power?{q}")
    print(f"Sent ATX power action: {args.action}")


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="glkvm",
        description="Control a GL.iNet Comet / PiKVM-compatible GLKVM over HTTPS.",
    )
    p.add_argument("--host", default=os.environ.get("GLKVM_HOST", DEFAULT_HOST), help="GLKVM base URL")
    p.add_argument("--schema", default=None, help="varlock .env.schema path for GLKVM_PASSWORD")
    p.add_argument("--password-file", default=None, help="Read GLKVM admin password from file")
    p.add_argument("--insecure", action="store_true", help="Skip TLS certificate verification")
    p.add_argument("--json", action="store_true", help="Emit JSON output where supported")

    sub = p.add_subparsers(dest="cmd", required=True)

    sub.add_parser("status", help="Show HID, ATX, and virtual media status")

    p_snap = sub.add_parser("snap", help="Capture a live screen JPEG snapshot")
    p_snap.add_argument("output", nargs="?", default="glkvm-snapshot.jpg", help="Output path or '-' for stdout")

    p_key = sub.add_parser("key", help="Send one or more HID keys (e.g. down enter f7)")
    p_key.add_argument("keys", nargs="+", help="Key names or aliases")
    p_key.add_argument("--delay", type=float, default=0.15, help="Delay between keys in seconds")

    p_combo = sub.add_parser("combo", help="Send a key combination (e.g. ctrl+alt+del)")
    p_combo.add_argument("combo", help="Plus-separated key combo")
    p_combo.add_argument("--hold", type=float, default=0.15, help="Hold duration in seconds")

    p_spam = sub.add_parser("spam", help="Repeatedly tap a key (useful for BIOS / boot menu)")
    p_spam.add_argument("key", help="Key name or alias (e.g. f7, del, f2)")
    p_spam.add_argument("--seconds", type=float, default=10.0, help="Duration in seconds")
    p_spam.add_argument("--interval", type=float, default=0.35, help="Interval between taps")

    p_type = sub.add_parser("type", help="Type literal text over HID")
    p_type.add_argument("text", help="Text to type")
    p_type.add_argument("--enter", action="store_true", help="Press Enter after typing")

    p_msd = sub.add_parser("msd", help="Manage virtual USB/CD-ROM media")
    msd_sub = p_msd.add_subparsers(dest="msd_cmd", required=True)
    msd_sub.add_parser("list", help="List uploaded images and mount status")

    p_up = msd_sub.add_parser("upload", help="Upload an ISO/IMG to KVM storage")
    p_up.add_argument("file", help="Local ISO/IMG file path")
    p_up.add_argument("--name", default=None, help="Remote image filename")
    p_up.add_argument("--mount", action="store_true", help="Mount immediately after uploading")
    p_up.add_argument("--flash", action="store_true", help="Mount as flash drive instead of CD-ROM")
    p_up.add_argument("--rw", action="store_true", help="Mount read-write (flash mode)")

    p_mnt = msd_sub.add_parser("mount", help="Mount an uploaded image")
    p_mnt.add_argument("image", help="Remote image filename")
    p_mnt.add_argument("--flash", action="store_true", help="Mount as flash drive instead of CD-ROM")
    p_mnt.add_argument("--rw", action="store_true", help="Mount read-write (flash mode)")

    msd_sub.add_parser("unmount", help="Disconnect virtual media")

    p_rm = msd_sub.add_parser("remove", help="Remove an uploaded image from KVM storage")
    p_rm.add_argument("image", help="Remote image filename")

    p_pwr = sub.add_parser("power", help="ATX power control (if wired)")
    p_pwr.add_argument("action", choices=["status", "on", "off", "off-hard", "reset"])

    return p


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    password = ensure_password_or_reexec(args)
    client = GlkvmClient(args.host, insecure=args.insecure)
    client.login(password)

    handlers = {
        "status": cmd_status,
        "snap": cmd_snap,
        "key": cmd_key,
        "combo": cmd_combo,
        "spam": cmd_spam,
        "type": cmd_type,
        "msd": cmd_msd,
        "power": cmd_power,
    }
    handlers[args.cmd](client, args)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except RuntimeError as exc:
        print(f"glkvm: {exc}", file=sys.stderr)
        raise SystemExit(1)
