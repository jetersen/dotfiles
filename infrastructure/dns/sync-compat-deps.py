#!/usr/bin/env python3
"""Synchronize DNSControl replace directives into infrastructure/dns/compat/go.mod."""

import argparse
import json
import subprocess
from pathlib import Path

DNSCONTROL_MODULE = "github.com/DNSControl/dnscontrol/v5"
MIEKG_DNS_MODULE = "codeberg.org/miekg/dns"


def read_go_mod(path: Path, runner=subprocess.run) -> dict:
    result = runner(
        ["go", "mod", "edit", "-json", str(path)],
        stdout=subprocess.PIPE,
        check=True,
        text=True,
    )
    return json.loads(result.stdout)


def module_requirement(go_mod: dict, module_path: str) -> str | None:
    for entry in go_mod.get("Require") or []:
        if entry.get("Path") == module_path:
            return entry.get("Version")
    return None


def module_replaces(go_mod: dict) -> dict[tuple[str, str], tuple[str, str]]:
    replaces: dict[tuple[str, str], tuple[str, str]] = {}
    for entry in go_mod.get("Replace") or []:
        old = entry.get("Old") or {}
        new = entry.get("New") or {}
        new_version = new.get("Version") or ""
        if not new_version:
            continue
        replaces[(old["Path"], old.get("Version") or "")] = (new["Path"], new_version)
    return replaces


def format_old_spec(old_path: str, old_version: str) -> str:
    return f"{old_path}@{old_version}" if old_version else old_path


def download_dnscontrol_gomod(compat_dir: Path, version: str, runner=subprocess.run) -> Path:
    result = runner(
        ["go", "-C", str(compat_dir), "mod", "download", "-json", f"{DNSCONTROL_MODULE}@{version}"],
        stdout=subprocess.PIPE,
        check=True,
        text=True,
    )
    data = json.loads(result.stdout)
    return Path(data["GoMod"])


def sync_compat_deps(compat_dir: Path, check: bool = False, runner=subprocess.run) -> bool:
    compat_gomod_path = compat_dir / "go.mod"
    compat_mod = read_go_mod(compat_gomod_path, runner=runner)
    dnscontrol_version = module_requirement(compat_mod, DNSCONTROL_MODULE)
    if not dnscontrol_version:
        raise ValueError(f"{DNSCONTROL_MODULE} not found in {compat_gomod_path}")

    upstream_gomod_path = download_dnscontrol_gomod(compat_dir, dnscontrol_version, runner=runner)
    upstream_mod = read_go_mod(upstream_gomod_path, runner=runner)

    current_replaces = module_replaces(compat_mod)
    desired_replaces = module_replaces(upstream_mod)
    replaces_match = current_replaces == desired_replaces

    if check:
        if not replaces_match:
            raise SystemExit(
                "infrastructure/dns/compat/go.mod replace directives do not match "
                f"{DNSCONTROL_MODULE}@{dnscontrol_version}; "
                "run python3 infrastructure/dns/sync-compat-deps.py"
            )
        return False

    edit_args: list[str] = []
    for old_key in sorted(current_replaces):
        if old_key not in desired_replaces:
            edit_args.append(f"-dropreplace={format_old_spec(*old_key)}")
    for old_key, (new_path, new_version) in sorted(desired_replaces.items()):
        if current_replaces.get(old_key) != (new_path, new_version):
            edit_args.append(f"-replace={format_old_spec(*old_key)}={new_path}@{new_version}")

    upstream_miekg = module_requirement(upstream_mod, MIEKG_DNS_MODULE)
    current_miekg = module_requirement(compat_mod, MIEKG_DNS_MODULE)
    if upstream_miekg and current_miekg != upstream_miekg:
        edit_args.append(f"-require={MIEKG_DNS_MODULE}@{upstream_miekg}")

    if not edit_args:
        return False

    runner(["go", "-C", str(compat_dir), "mod", "edit", *edit_args], check=True)
    runner(["go", "-C", str(compat_dir), "mod", "tidy"], check=True)
    return True


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify replace directives match DNSControl without modifying files.",
    )
    args = parser.parse_args(argv)
    compat_dir = Path(__file__).resolve().parent / "compat"
    sync_compat_deps(compat_dir, check=args.check)


if __name__ == "__main__":
    main()
