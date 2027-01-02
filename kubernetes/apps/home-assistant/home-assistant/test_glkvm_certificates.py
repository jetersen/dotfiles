"""Check GLKVM retry and notification behavior without contacting the KVM."""

import tempfile
import unittest
from pathlib import Path

import yaml
from homeassistant import loader
from homeassistant.core import Context, HomeAssistant, SupportsResponse
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers.script import Script


class CertificateSyncTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.hass = HomeAssistant(directory.name)
        self.addAsyncCleanup(self.hass.async_stop)
        loader.async_setup(self.hass)
        self.calls = []
        self.hass.states.async_set("device_tracker.glkvm", "home")
        package = yaml.safe_load(Path(__file__).with_name("glkvm_certificates.yaml").read_text())
        actions = package["automation"][0]["actions"]
        for step in actions:
            for action in [step, *step.get("then", [])]:
                if "delay" in action:
                    action["delay"] = 0
        self.script = Script(self.hass, cv.SCRIPT_SCHEMA(actions), "KVM sync", "automation")

    async def run_sync(self, *returncodes, disconnect=False):
        codes = iter(returncodes)

        async def sync(call):
            self.calls.append("sync")
            if disconnect:
                self.hass.states.async_set("device_tracker.glkvm", "not_home")
            return {"returncode": next(codes)}

        async def notify(call):
            self.calls.append("notify")

        self.hass.services.async_register(
            "shell_command", "glkvm_sync_certificate", sync, supports_response=SupportsResponse.ONLY
        )
        self.hass.services.async_register("persistent_notification", "create", notify)
        await self.script.async_run(context=Context())

    async def test_success(self):
        await self.run_sync(0)
        self.assertEqual(self.calls, ["sync"])

    async def test_retry_success(self):
        await self.run_sync(1, 0)
        self.assertEqual(self.calls, ["sync", "sync"])

    async def test_retry_failure(self):
        await self.run_sync(1, 1)
        self.assertEqual(self.calls, ["sync", "sync", "notify"])

    async def test_disconnect_skips_retry(self):
        await self.run_sync(1, disconnect=True)
        self.assertEqual(self.calls, ["sync"])
