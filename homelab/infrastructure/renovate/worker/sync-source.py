"""Synchronize patched source pins with digest-pinned release images."""

import argparse
import hashlib
import re
import urllib.request
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("component", nargs="?", choices=["worker", "operator"], default="worker")
parser.add_argument("--check", action="store_true")
args = parser.parse_args()
operator = args.component == "operator"
repo = "mogenius/renovate-operator" if operator else "renovatebot/renovate"
dockerfile = Path("infrastructure/renovate") / args.component / "Dockerfile"
text = dockerfile.read_text()
release = r"\d+\.\d+\.\d+"
bases = re.findall(
    rf"(?m)^FROM ghcr\.io/{re.escape(repo)}:({release})@sha256:[a-f0-9]{{64}}$", text
)
if len(bases) != 1:
    raise ValueError("Expected exactly one digest-pinned release")
version = bases[0]
if operator:
    chart = Path("kubernetes/apps/renovate/app/source.yaml").read_text()
    if re.findall(r"(?m)^    tag: (\S+)$", chart) != [version]:
        raise ValueError("Operator chart and image releases must match")
    metadata = rf"(-X main\.Version=){release}(?=-events\.\d+')"
else:
    metadata = rf"""(require\("/usr/local/renovate/package\.json"\)\.version'\)" = ){release}"""
updated, checks = re.subn(metadata, rf"\g<1>{version}", text)
prefix = f"https://api.github.com/repos/{repo}/tarball/"
archive = rf"(?m)^ADD --checksum=sha256:([a-f0-9]{{64}}) {re.escape(prefix)}{release} "
pins = re.findall(archive, updated)
if len(pins) != 1 or checks != 1:
    raise ValueError("Expected exactly one source pin and version marker")
url = prefix + version
# The subsequent container build verifies the pinned checksum against the downloaded bytes.
checksum = pins[0]
if not args.check:
    with urllib.request.urlopen(url, timeout=60) as response:
        checksum = hashlib.file_digest(response, "sha256").hexdigest()
updated = re.sub(archive, f"ADD --checksum=sha256:{checksum} {url} ", updated)
if args.check:
    if updated != text:
        raise ValueError("Source archive or version marker does not match the base image")
else:
    dockerfile.write_text(updated)
