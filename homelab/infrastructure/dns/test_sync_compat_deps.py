"""Regression tests for DNSControl compatibility go.mod synchronization."""

import importlib.util
import json
import subprocess
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "sync_compat_deps", Path(__file__).with_name("sync-compat-deps.py")
)
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


class SyncCompatDepsTests(unittest.TestCase):
    def test_module_replaces_skips_local_path_replacements(self):
        go_mod = {
            "Replace": [
                {
                    "Old": {"Path": "codeberg.org/miekg/dns"},
                    "New": {
                        "Path": "codeberg.org/TomOnTime/dns",
                        "Version": "v0.6.116-0.20261205151104-0f78013a0ade",
                    },
                },
                {
                    "Old": {"Path": "example.com/local"},
                    "New": {"Path": "../local"},
                },
            ]
        }
        self.assertEqual(
            sync.module_replaces(go_mod),
            {
                ("codeberg.org/miekg/dns", ""): (
                    "codeberg.org/TomOnTime/dns",
                    "v0.6.116-0.20261205151104-0f78013a0ade",
                )
            },
        )

    def test_check_fails_when_replace_directives_diverge(self):
        compat_dir = Path("/tmp/compat")
        upstream_path = Path("/tmp/upstream/go.mod")
        compat_json = {
            "Require": [
                {"Path": sync.DNSCONTROL_MODULE, "Version": "v5.13.0"},
                {"Path": sync.MIEKG_DNS_MODULE, "Version": "v0.6.158"},
            ],
            "Replace": None,
        }
        upstream_json = {
            "Require": [{"Path": sync.MIEKG_DNS_MODULE, "Version": "v0.6.158"}],
            "Replace": [
                {
                    "Old": {"Path": sync.MIEKG_DNS_MODULE},
                    "New": {
                        "Path": "codeberg.org/TomOnTime/dns",
                        "Version": "v0.6.116-0.20261205151104-0f78013a0ade",
                    },
                }
            ],
        }

        def fake_run(cmd, stdout=None, check=False, text=False):
            if cmd[:3] == ["go", "mod", "edit"] and cmd[-1] == str(compat_dir / "go.mod"):
                return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(compat_json))
            if "download" in cmd:
                return subprocess.CompletedProcess(
                    cmd, 0, stdout=json.dumps({"GoMod": str(upstream_path)})
                )
            if cmd[:3] == ["go", "mod", "edit"] and cmd[-1] == str(upstream_path):
                return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(upstream_json))
            raise AssertionError(f"Unexpected command: {cmd}")

        with self.assertRaises(SystemExit):
            sync.sync_compat_deps(compat_dir, check=True, runner=fake_run)

    def test_sync_drops_stale_replaces_updates_miekg_and_tidies(self):
        compat_dir = Path("/tmp/compat")
        upstream_path = Path("/tmp/upstream/go.mod")
        compat_json = {
            "Require": [
                {"Path": sync.DNSCONTROL_MODULE, "Version": "v5.14.0"},
                {"Path": sync.MIEKG_DNS_MODULE, "Version": "v0.6.155"},
            ],
            "Replace": [
                {
                    "Old": {"Path": sync.MIEKG_DNS_MODULE},
                    "New": {
                        "Path": "codeberg.org/TomOnTime/dns",
                        "Version": "v0.6.116-0.20261205151104-0f78013a0ade",
                    },
                }
            ],
        }
        upstream_json = {
            "Require": [{"Path": sync.MIEKG_DNS_MODULE, "Version": "v0.6.160"}],
            "Replace": None,
        }
        mutating_calls: list[list[str]] = []

        def fake_run(cmd, stdout=None, check=False, text=False):
            if cmd[:3] == ["go", "mod", "edit"] and cmd[-1] == str(compat_dir / "go.mod"):
                return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(compat_json))
            if "download" in cmd:
                return subprocess.CompletedProcess(
                    cmd, 0, stdout=json.dumps({"GoMod": str(upstream_path)})
                )
            if cmd[:3] == ["go", "mod", "edit"] and cmd[-1] == str(upstream_path):
                return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(upstream_json))
            mutating_calls.append(cmd)
            return subprocess.CompletedProcess(cmd, 0, stdout="")

        changed = sync.sync_compat_deps(compat_dir, check=False, runner=fake_run)
        self.assertTrue(changed)
        self.assertEqual(
            mutating_calls,
            [
                [
                    "go",
                    "-C",
                    str(compat_dir),
                    "mod",
                    "edit",
                    f"-dropreplace={sync.MIEKG_DNS_MODULE}",
                    f"-require={sync.MIEKG_DNS_MODULE}@v0.6.160",
                ],
                ["go", "-C", str(compat_dir), "mod", "tidy"],
            ],
        )


if __name__ == "__main__":
    unittest.main()
