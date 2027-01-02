"""Regression tests for checksum-verified TrueNAS SDK and plugin restoration."""

import hashlib
import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "restore_provider", Path(__file__).with_name("restore-provider.py")
)
restore_provider = importlib.util.module_from_spec(spec)
spec.loader.exec_module(restore_provider)


class RestoreProviderTests(unittest.TestCase):
    def test_extract_stack_provider_versions_collects_unique_truenas_versions(self):
        export_data = {
            "deployment": {
                "resources": [
                    {"type": "pulumi:pulumi:Stack"},
                    {"type": "pulumi:providers:aws", "inputs": {"version": "7.55.0"}},
                    {"type": "pulumi:providers:truenas", "inputs": {"version": "v0.3.1"}},
                    {"type": "pulumi:providers:truenas", "outputs": {"version": "0.3.1"}},
                    {"type": "pulumi:providers:truenas", "outputs": {"version": "0.4.0"}},
                ]
            }
        }
        self.assertEqual(
            restore_provider.extract_stack_provider_versions(export_data),
            ["0.3.1", "0.4.0"],
        )

    def test_parse_installed_plugin_versions_filters_kind_and_name(self):
        plugins = [
            {"kind": "resource", "name": "aws", "version": "7.55.0"},
            {"kind": "language", "name": "truenas", "version": "0.1.0"},
            {"kind": "resource", "name": "truenas", "version": "v0.3.1"},
        ]
        self.assertEqual(restore_provider.parse_installed_plugin_versions(plugins), {"0.3.1"})

    def test_platform_target_maps_common_architectures(self):
        self.assertEqual(restore_provider.platform_target("Linux", "x86_64"), ("linux", "amd64"))
        self.assertEqual(restore_provider.platform_target("Darwin", "arm64"), ("darwin", "arm64"))
        with self.assertRaises(ValueError):
            restore_provider.platform_target("Linux", "riscv64")

    def test_download_verified_checks_sha256(self):
        payload = b"plugin-archive-bytes"
        digest = hashlib.sha256(payload).hexdigest()
        asset = "pulumi-resource-truenas-v0.4.0-linux-amd64.tar.gz"
        base = "https://github.com/jetersen/pulumi-truenas/releases/download/v0.4.0"
        responses = {
            f"{base}/checksums.txt": f"{digest}  ./{asset}\n".encode(),
            f"{base}/{asset}": payload,
        }
        self.assertEqual(
            restore_provider.download_verified("0.4.0", asset, fetcher=responses.__getitem__),
            payload,
        )

        tampered = dict(responses, **{f"{base}/{asset}": b"corrupted"})
        with self.assertRaises(SystemExit):
            restore_provider.download_verified("0.4.0", asset, fetcher=tampered.__getitem__)

    def test_install_plugins_skips_installed_and_installs_missing_versions(self):
        os_name, arch = restore_provider.platform_target()
        payload = b"tarball"
        digest = hashlib.sha256(payload).hexdigest()
        asset = f"pulumi-resource-truenas-v0.4.0-{os_name}-{arch}.tar.gz"
        base = "https://github.com/jetersen/pulumi-truenas/releases/download/v0.4.0"
        responses = {
            f"{base}/checksums.txt": f"{digest}  ./{asset}\n".encode(),
            f"{base}/{asset}": payload,
        }
        calls: list[list[str]] = []

        def fake_run(cmd, check=False):
            self.assertTrue(check)
            self.assertTrue(Path(cmd[cmd.index("--file") + 1]).read_bytes() == payload)
            calls.append(cmd)

        installed = restore_provider.install_plugins(
            ["0.3.1", "0.4.0", "0.4.0"],
            installed={"0.3.1"},
            fetcher=responses.__getitem__,
            runner=fake_run,
        )
        self.assertEqual(installed, ["0.4.0"])
        self.assertEqual(len(calls), 1)
        self.assertEqual(
            calls[0][:6], ["pulumi", "plugin", "install", "resource", "truenas", "v0.4.0"]
        )
        self.assertIn("--exact", calls[0])


if __name__ == "__main__":
    unittest.main()
