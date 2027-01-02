#!/usr/bin/env python3
"""Restore checksum-verified TrueNAS provider SDK and resource plugin assets."""

import argparse
import hashlib
import json
import platform
import subprocess
import tempfile
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

RELEASE_URL = "https://github.com/jetersen/pulumi-truenas/releases/download/v{version}"
PROVIDER_PACKAGE = "Jetersen.Pulumi.TrueNas"
PROVIDER_RESOURCE_TYPE = "pulumi:providers:truenas"


def project_provider_version(root: Path) -> str:
    project = ET.parse(root / "Homelab.TrueNas.csproj")
    for package in project.iter("PackageReference"):
        if package.attrib.get("Include") == PROVIDER_PACKAGE:
            return package.attrib["Version"].lstrip("v")
    raise ValueError(f"PackageReference {PROVIDER_PACKAGE} not found")


def extract_stack_provider_versions(export_data: dict) -> list[str]:
    versions: list[str] = []
    resources = export_data.get("deployment", {}).get("resources", [])
    for resource in resources:
        if resource.get("type") != PROVIDER_RESOURCE_TYPE:
            continue
        raw = resource.get("inputs", {}).get("version") or resource.get("outputs", {}).get(
            "version"
        )
        if isinstance(raw, str) and raw.strip():
            version = raw.strip().lstrip("v")
            if version not in versions:
                versions.append(version)
    return versions


def stack_provider_versions(root: Path, stack: str) -> list[str]:
    result = subprocess.run(
        ["pulumi", "-C", str(root), "stack", "export", "--stack", stack, "--non-interactive"],
        stdout=subprocess.PIPE,
        check=True,
        text=True,
    )
    return extract_stack_provider_versions(json.loads(result.stdout))


def parse_installed_plugin_versions(plugin_list: list[dict]) -> set[str]:
    installed: set[str] = set()
    for plugin in plugin_list:
        if plugin.get("kind") == "resource" and plugin.get("name") == "truenas":
            version = plugin.get("version")
            if isinstance(version, str) and version.strip():
                installed.add(version.strip().lstrip("v"))
    return installed


def installed_plugin_versions() -> set[str]:
    result = subprocess.run(
        ["pulumi", "plugin", "ls", "--json"],
        stdout=subprocess.PIPE,
        check=True,
        text=True,
    )
    return parse_installed_plugin_versions(json.loads(result.stdout))


def platform_target(
    system: str | None = None,
    machine: str | None = None,
) -> tuple[str, str]:
    os_name = (system or platform.system()).lower()
    if os_name not in {"linux", "darwin", "windows"}:
        raise ValueError(f"Unsupported OS for TrueNAS provider plugin: {os_name}")
    arch_raw = (machine or platform.machine()).lower()
    arch_map = {
        "x86_64": "amd64",
        "amd64": "amd64",
        "aarch64": "arm64",
        "arm64": "arm64",
    }
    arch = arch_map.get(arch_raw)
    if arch is None:
        raise ValueError(f"Unsupported architecture for TrueNAS provider plugin: {arch_raw}")
    return os_name, arch


def lookup_checksum(checksums_text: str, asset_name: str) -> str:
    for line in checksums_text.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[-1].removeprefix("./") == asset_name:
            return parts[0]
    raise ValueError(f"Checksum for {asset_name} not found")


def fetch_url(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=60) as response:
        return response.read()


def download_verified(version: str, asset_name: str, fetcher=fetch_url) -> bytes:
    base = RELEASE_URL.format(version=version)
    checksums = fetcher(f"{base}/checksums.txt").decode()
    expected = lookup_checksum(checksums, asset_name)
    data = fetcher(f"{base}/{asset_name}")
    if hashlib.sha256(data).hexdigest() != expected:
        raise SystemExit(f"Provider asset checksum mismatch for {asset_name}")
    return data


def restore_sdk(root: Path, version: str, fetcher=fetch_url) -> Path:
    name = f"{PROVIDER_PACKAGE}.{version}.nupkg"
    data = download_verified(version, name, fetcher=fetcher)
    packages_dir = root / ".packages"
    packages_dir.mkdir(exist_ok=True)
    destination = packages_dir / name
    destination.write_bytes(data)
    print(f"Verified {name}")
    return destination


def install_plugins(
    versions: list[str],
    installed: set[str] | None = None,
    fetcher=fetch_url,
    runner=subprocess.run,
) -> list[str]:
    already_installed = installed_plugin_versions() if installed is None else installed
    os_name, arch = platform_target()
    installed_now: list[str] = []
    for version in dict.fromkeys(versions):
        if version in already_installed:
            print(f"Plugin truenas v{version} already installed")
            continue
        asset_name = f"pulumi-resource-truenas-v{version}-{os_name}-{arch}.tar.gz"
        data = download_verified(version, asset_name, fetcher=fetcher)
        with tempfile.TemporaryDirectory() as tmpdir:
            archive = Path(tmpdir) / asset_name
            archive.write_bytes(data)
            runner(
                [
                    "pulumi",
                    "plugin",
                    "install",
                    "resource",
                    "truenas",
                    f"v{version}",
                    "--file",
                    str(archive),
                    "--exact",
                ],
                check=True,
            )
        print(f"Installed {asset_name}")
        installed_now.append(version)
    return installed_now


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--install-plugins",
        action="store_true",
        help="Also install the Pulumi TrueNAS resource plugin from GitHub release assets.",
    )
    parser.add_argument(
        "--plugins-only",
        action="store_true",
        help="Install Pulumi TrueNAS resource plugins without restoring the NuGet SDK.",
    )
    parser.add_argument(
        "--stack",
        help="Include TrueNAS provider versions referenced in the given Pulumi stack state.",
    )
    args = parser.parse_args(argv)

    root = Path(__file__).resolve().parent
    version = project_provider_version(root)
    if not args.plugins_only:
        restore_sdk(root, version)
    if args.install_plugins or args.plugins_only:
        versions = [version]
        if args.stack:
            versions.extend(stack_provider_versions(root, args.stack))
        install_plugins(versions)


if __name__ == "__main__":
    main()
