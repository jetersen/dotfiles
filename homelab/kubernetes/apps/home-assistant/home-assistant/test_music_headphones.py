"""Exercise headphone actions in an isolated, matching Home Assistant runtime."""

import asyncio
import json
import tempfile
import unittest
from copy import deepcopy
from datetime import datetime, timedelta
from pathlib import Path
from time import monotonic
from unittest.mock import patch
from zoneinfo import ZoneInfo

import yaml
from homeassistant import loader
from homeassistant.config_entries import ConfigEntries
from homeassistant.core import Context, HomeAssistant, State, SupportsResponse
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.script import Script
from homeassistant.helpers.template import Template
from homeassistant.setup import async_setup_component

PACKAGE = yaml.safe_load(Path(__file__).with_name("music_headphones.yaml").read_text())
PHONE = "media_player.my_phone"
ROCKET = "media_player.rocket"
FRAMEWORK = "media_player.framework"
BLUETOOTH = "sensor.cph2709_bluetooth_connection"


class HeadphoneTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.hass = HomeAssistant(self.directory.name)
        loader.async_setup(self.hass)
        self.local_now = datetime(2026, 11, 3, 12, tzinfo=ZoneInfo("Europe/Copenhagen"))
        clock_started = monotonic()

        def local_clock(time_zone=None):
            current = self.local_now + timedelta(seconds=monotonic() - clock_started)
            return current.astimezone(time_zone) if time_zone else current

        clock = patch("homeassistant.util.dt.now", side_effect=local_clock)
        clock.start()
        self.addCleanup(clock.stop)
        entry_lookup = patch(
            "homeassistant.helpers.template.extensions.config_entries.ConfigEntryExtension.config_entry_id",
            return_value="fixture_music_entry",
        )
        entry_lookup.start()
        self.addCleanup(entry_lookup.stop)
        self.library_items = {"playlist": [], "track": []}
        self.library_requests = []
        self.library_failures = set()
        self.media_failures = set()
        self.library_hook = None
        self.calls = []
        self.launches = []
        self.queue_hook = None
        self.acknowledge_volume = True
        self.volume_hook = None
        self.speaker_commands = []
        self.speaker_acknowledges = True
        self.speaker_delay = 0
        self.unmute_delay = 0
        self.speaker_success = True
        self.speaker_wrong_request = False
        self.timeline = []
        self.queues = {PHONE: 3, ROCKET: 3, FRAMEWORK: 3}

        async def queue(call):
            entity = call.data["entity_id"]
            if isinstance(entity, list):
                entity = entity[0]
            if self.queue_hook:
                self.queue_hook()
            return {entity: {"items": self.queues[entity]}}

        async def library(call):
            self.library_requests.append(dict(call.data))
            media_type = call.data["media_type"]
            if media_type in self.library_failures:
                raise HomeAssistantError("Fixture library unavailable")
            if self.library_hook:
                self.library_hook()
            return {"items": self.library_items[media_type]}

        async def fill_queue(call):
            await self.fill_script.async_run(call.data, context=call.context)

        async def record(call):
            self.timeline.append((call.domain, call.service))
            if call.domain == "mqtt":
                # The real MQTT service coerces templated payloads to strings.
                payload_text = str(call.data["payload"])
                payload = json.loads(payload_text)
                self.speaker_commands.append({**call.data, "payload": payload_text})
                if call.data["topic"] == "rocket/audio/music/launch":
                    self.hass.states.async_set(ROCKET, "idle")
                    self.hass.loop.call_later(
                        0.02,
                        self.hass.states.async_set,
                        ROCKET,
                        "idle",
                        {"volume_level": 0.3, "is_volume_muted": False},
                    )
                    self.hass.states.async_set("binary_sensor.music_headphones_playback", "off")
                    return
                if self.speaker_delay:
                    await asyncio.sleep(self.speaker_delay)
                if self.speaker_acknowledges:
                    current = self.hass.states.get("number.rocket_speaker_volume")
                    self.hass.states.async_set(
                        "number.rocket_speaker_volume",
                        str(min(float(current.state), 50)),
                        {
                            "request_id": "stale"
                            if self.speaker_wrong_request
                            else payload["request_id"],
                            "limit_ok": self.speaker_success,
                            "muted": not self.speaker_success,
                        },
                    )
                return
            if call.domain == "media_player" and call.service == "volume_mute":
                if self.unmute_delay:
                    await asyncio.sleep(self.unmute_delay)
                state = self.hass.states.get(ROCKET)
                self.hass.states.async_set(
                    ROCKET, state.state, {**state.attributes, "is_volume_muted": False}
                )
            if call.data.get("message") == "command_activity":
                self.launches.append(dict(call.data))
            else:
                self.calls.append((call.domain, call.service, dict(call.data)))
                if call.domain == "music_assistant" and call.service == "play_media":
                    if call.data["media_id"] in self.media_failures:
                        raise HomeAssistantError("Fixture media unavailable")
                    self.queues[call.data["entity_id"][0]] = 5
                if call.domain == "media_player" and call.service == "volume_set":
                    if self.acknowledge_volume:
                        state = self.hass.states.get(ROCKET)
                        self.hass.states.async_set(
                            ROCKET,
                            state.state,
                            {**state.attributes, "volume_level": call.data["volume_level"]},
                        )
                    if self.volume_hook:
                        self.volume_hook()

        self.hass.services.async_register(
            "music_assistant", "get_queue", queue, supports_response=SupportsResponse.ONLY
        )
        self.hass.services.async_register(
            "music_assistant", "get_library", library, supports_response=SupportsResponse.ONLY
        )
        self.hass.services.async_register("script", "music_headphones_fill_queue", fill_queue)
        self.fill_script = Script(
            self.hass,
            cv.SCRIPT_SCHEMA(PACKAGE["script"]["music_headphones_fill_queue"]["sequence"]),
            "Empty queue regression",
            "script",
        )
        for domain, service in [
            ("music_assistant", "transfer_queue"),
            ("music_assistant", "play_media"),
            ("media_player", "media_play"),
            ("media_player", "volume_set"),
            ("media_player", "volume_mute"),
            ("mqtt", "publish"),
            ("notify", "mobile_app_oneplus_nord_5"),
            ("script", "music_headphones_prompt"),
        ]:
            self.hass.services.async_register(domain, service, record)
        for entity in [PHONE, ROCKET, FRAMEWORK]:
            self.hass.states.async_set(
                entity,
                "paused",
                {"volume_level": 0.34, "is_volume_muted": False} if entity == ROCKET else {},
            )
        self.hass.states.async_set("number.rocket_speaker_volume", "35", {"muted": False})
        self.hass.states.async_set(BLUETOOTH, "1", {"connected_paired_devices": ["WH-1000XM6"]})
        sequence = deepcopy(PACKAGE["script"]["music_headphones_play"]["sequence"])
        next(step for step in sequence if "wait_template" in step)["timeout"] = 0.1
        self.script = Script(
            self.hass,
            cv.SCRIPT_SCHEMA(sequence),
            "Headphone regression",
            "script",
        )

    async def asyncTearDown(self):
        await self.hass.async_stop()
        self.directory.cleanup()

    async def run_action(self, operation):
        await self.script.async_run({"operation": operation}, context=Context())

    async def test_disconnected_headphones_never_play_or_transfer(self):
        self.hass.states.async_set(BLUETOOTH, "0", {"connected_paired_devices": []})
        await self.run_action("resume")
        await self.run_action("transfer")
        await self.run_action("handoff")
        self.assertEqual(self.calls, [])
        self.assertEqual(self.launches, [])

    async def test_resume_uses_phone_queue(self):
        await self.run_action("resume")
        self.assertEqual(self.calls[0][:2], ("media_player", "media_play"))
        self.assertEqual(self.calls[0][2]["entity_id"], [PHONE])
        self.assertEqual(self.library_requests, [])

    async def test_resume_uses_online_replacement_phone(self):
        replacement = f"{PHONE}_2"
        self.hass.states.async_set(PHONE, "unavailable")
        self.hass.states.async_set(replacement, "paused")
        self.queues[replacement] = 3

        await self.run_action("resume")

        self.assertEqual(self.calls[0][:2], ("media_player", "media_play"))
        self.assertEqual(self.calls[0][2]["entity_id"], [replacement])

    async def test_return_prefers_playing_replacement_phone(self):
        replacement = f"{PHONE}_2"
        script = self.prepare_return()
        self.hass.states.async_set(PHONE, "paused")
        self.hass.states.async_set(replacement, "playing")
        self.queues[replacement] = 3

        await script.async_run(context=Context())

        self.assertEqual(self.calls[0][2]["source_player"], replacement)

    async def test_empty_phone_queue_without_fallback_explains_problem(self):
        self.queues[PHONE] = 0
        await self.run_action("resume")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][0], "notify")
        self.assertIn("empty", self.calls[0][2]["message"])

    async def test_empty_phone_queue_starts_recent_playlist(self):
        self.queues[PHONE] = 0
        self.library_items["playlist"] = [{"uri": "library://playlist/42"}]
        self.library_items["track"] = [{"uri": "library://track/99"}]
        await self.run_action("resume")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][:2], ("music_assistant", "play_media"))
        self.assertEqual(self.calls[0][2]["media_id"], "library://playlist/42")
        self.assertFalse(self.calls[0][2]["radio_mode"])
        self.assertEqual(self.calls[0][2]["enqueue"], "play")
        self.assertEqual(self.calls[0][2]["entity_id"], [PHONE])
        self.assertEqual(
            self.library_requests,
            [
                {
                    "config_entry_id": "fixture_music_entry",
                    "media_type": "playlist",
                    "order_by": "last_played_desc",
                    "limit": 1,
                }
            ],
        )

    async def test_empty_phone_queue_without_playlist_starts_recent_track_radio(self):
        self.queues[PHONE] = 0
        self.library_items["track"] = [{"uri": "library://track/99"}]
        await self.run_action("resume")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][2]["media_id"], "library://track/99")
        self.assertTrue(self.calls[0][2]["radio_mode"])
        self.assertEqual([r["media_type"] for r in self.library_requests], ["playlist", "track"])

    async def test_unplayable_playlist_falls_back_to_recent_track_radio(self):
        self.queues[PHONE] = 0
        self.library_items["playlist"] = [{"uri": "library://playlist/42"}]
        self.library_items["track"] = [{"uri": "library://track/99"}]
        self.media_failures.add("library://playlist/42")
        await self.run_action("resume")
        self.assertEqual(
            [c[2]["media_id"] for c in self.calls],
            [
                "library://playlist/42",
                "library://track/99",
            ],
        )
        self.assertTrue(self.calls[-1][2]["radio_mode"])

    async def test_failed_playlist_query_still_uses_recent_track(self):
        self.queues[PHONE] = 0
        self.library_failures.add("playlist")
        self.library_items["track"] = [{"uri": "library://track/99"}]
        await self.run_action("resume")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][2]["media_id"], "library://track/99")

    async def test_failed_track_query_does_not_reuse_playlist_response(self):
        self.queues[PHONE] = 0
        self.library_items["playlist"] = [{"uri": "library://playlist/42"}]
        self.media_failures.add("library://playlist/42")
        self.library_failures.add("track")
        await self.run_action("resume")
        self.assertEqual(
            [c[:2] for c in self.calls],
            [
                ("music_assistant", "play_media"),
                ("notify", "mobile_app_oneplus_nord_5"),
            ],
        )

    async def test_disconnect_while_loading_library_never_starts_music(self):
        self.queues[PHONE] = 0
        self.library_items["playlist"] = [{"uri": "library://playlist/42"}]
        self.library_hook = lambda: self.hass.states.async_set(
            BLUETOOTH, "0", {"connected_paired_devices": []}
        )
        await self.run_action("resume")
        self.assertEqual(self.calls, [])

    async def test_queue_populated_while_library_loads_is_preserved(self):
        self.queues[PHONE] = 0
        self.library_items["playlist"] = [{"uri": "library://playlist/42"}]
        self.library_hook = lambda: self.queues.update({PHONE: 3})
        await self.run_action("resume")
        self.assertEqual(self.calls, [])
        self.assertEqual(self.queues[PHONE], 3)

    async def test_transfer_prefers_playing_desktop_over_paused_queue(self):
        self.hass.states.async_set(FRAMEWORK, "playing")
        await self.run_action("transfer")
        self.assertEqual(self.calls[0][:2], ("music_assistant", "transfer_queue"))
        self.assertEqual(self.calls[0][2]["source_player"], FRAMEWORK)
        self.assertEqual(self.calls[0][2]["entity_id"], [PHONE])
        self.assertTrue(self.calls[0][2]["auto_play"])

    async def test_empty_desktop_queues_do_not_replace_phone_queue(self):
        self.queues[ROCKET] = self.queues[FRAMEWORK] = 0
        await self.run_action("transfer")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][0], "notify")
        self.assertIn("Neither desktop", self.calls[0][2]["message"])

    async def test_handoff_launches_app_and_transfers_playing_rocket(self):
        self.hass.states.async_set(ROCKET, "playing")
        await self.run_action("handoff")
        self.assertEqual(
            self.launches[0]["data"]["intent_package_name"], "io.music_assistant.client"
        )
        self.assertEqual(self.calls[0][2]["source_player"], ROCKET)
        self.assertTrue(self.calls[0][2]["auto_play"])

    async def test_handoff_prefers_playing_framework(self):
        self.hass.states.async_set(FRAMEWORK, "playing")
        await self.run_action("handoff")
        self.assertEqual(self.calls[0][2]["source_player"], FRAMEWORK)

    async def test_handoff_resumes_phone_with_no_active_desktop(self):
        await self.run_action("handoff")
        self.assertEqual([call[:2] for call in self.calls], [("media_player", "media_play")])

    async def test_away_handoff_resumes_phone_without_taking_playing_desktop(self):
        self.hass.states.async_set("input_boolean.at_home", "off")
        self.hass.states.async_set(ROCKET, "playing")
        await self.run_action("handoff")
        self.assertEqual(len(self.launches), 1)
        self.assertEqual([call[:2] for call in self.calls], [("media_player", "media_play")])
        self.assertEqual(self.calls[0][2]["entity_id"], [PHONE])

    async def test_away_handoff_with_empty_phone_queue_does_not_take_desktop(self):
        self.hass.states.async_set("input_boolean.at_home", "off")
        self.hass.states.async_set(ROCKET, "playing")
        self.queues[PHONE] = 0
        await self.run_action("handoff")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][0], "notify")
        self.assertIn("empty", self.calls[0][2]["message"])

    async def test_weekday_morning_at_home_resumes_phone_at_window_boundaries(self):
        self.hass.states.async_set("input_boolean.at_home", "on")
        self.hass.states.async_set(ROCKET, "playing")
        for day in range(2, 7):  # Monday through Friday.
            for hour, minute in [(6, 0), (9, 59)]:
                with self.subTest(day=day, hour=hour, minute=minute):
                    self.local_now = datetime(
                        2026, 11, day, hour, minute, tzinfo=ZoneInfo("Europe/Copenhagen")
                    )
                    self.calls.clear()
                    await self.run_action("handoff")
                    self.assertEqual([c[:2] for c in self.calls], [("media_player", "media_play")])
                    self.assertEqual(self.calls[0][2]["entity_id"], [PHONE])

    async def test_outside_morning_or_on_weekends_keeps_desktop_handoff(self):
        self.hass.states.async_set("input_boolean.at_home", "on")
        self.hass.states.async_set(ROCKET, "playing")
        for day, hour, minute in [(3, 5, 59), (3, 10, 0), (7, 8, 0), (8, 8, 0)]:
            with self.subTest(day=day, hour=hour, minute=minute):
                self.local_now = datetime(
                    2026, 11, day, hour, minute, tzinfo=ZoneInfo("Europe/Copenhagen")
                )
                self.calls.clear()
                await self.run_action("handoff")
                self.assertEqual(self.calls[0][:2], ("music_assistant", "transfer_queue"))
                self.assertEqual(self.calls[0][2]["source_player"], ROCKET)

    async def test_morning_empty_phone_queue_does_not_take_desktop(self):
        self.local_now = self.local_now.replace(hour=8)
        self.hass.states.async_set("input_boolean.at_home", "on")
        self.hass.states.async_set(ROCKET, "playing")
        self.queues[PHONE] = 0
        await self.run_action("handoff")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][0], "notify")
        self.assertIn("empty", self.calls[0][2]["message"])

    async def test_morning_manual_transfer_still_uses_desktop(self):
        self.local_now = self.local_now.replace(hour=8)
        self.hass.states.async_set("input_boolean.at_home", "on")
        self.hass.states.async_set(ROCKET, "playing")
        await self.run_action("transfer")
        self.assertEqual(self.calls[0][:2], ("music_assistant", "transfer_queue"))
        self.assertEqual(self.calls[0][2]["source_player"], ROCKET)

    async def test_weekend_away_still_resumes_phone(self):
        self.local_now = datetime(2026, 11, 7, 8, tzinfo=ZoneInfo("Europe/Copenhagen"))
        self.hass.states.async_set("input_boolean.at_home", "off")
        await self.run_action("handoff")
        self.assertEqual([c[:2] for c in self.calls], [("media_player", "media_play")])

    async def test_handoff_waits_for_phone_to_reconnect(self):
        self.hass.states.async_set(PHONE, "unavailable")
        self.hass.states.async_set(ROCKET, "playing")
        task = asyncio.create_task(self.run_action("handoff"))
        await asyncio.sleep(0.01)
        self.assertEqual(self.calls, [])
        self.assertEqual(len(self.launches), 1)
        self.hass.states.async_set(PHONE, "idle")
        await task
        self.assertEqual(self.calls[0][2]["source_player"], ROCKET)

    async def test_disconnect_during_startup_prevents_transfer(self):
        self.hass.states.async_set(PHONE, "unavailable")
        self.hass.states.async_set(ROCKET, "playing")
        task = asyncio.create_task(self.run_action("handoff"))
        await asyncio.sleep(0.01)
        self.hass.states.async_set(BLUETOOTH, "0", {"connected_paired_devices": []})
        self.hass.states.async_set(PHONE, "idle")
        await task
        self.assertEqual(self.calls, [])

    def prepare_return(self, deadline_seconds=None):
        for entity, state in {
            "input_boolean.at_home": "on",
            "binary_sensor.rocket_sensor_power": "on",
            "binary_sensor.music_headphones_playback": "on",
            PHONE: "playing",
        }.items():
            self.hass.states.async_set(entity, state)
        self.hass.states.async_set(BLUETOOTH, "0", {"connected_paired_devices": []})
        sequence = deepcopy(PACKAGE["script"]["music_headphones_return"]["sequence"])
        for step in sequence:
            if deadline_seconds is not None and "music_deadline" in step.get("variables", {}):
                step["variables"]["music_deadline"] = (
                    "{{ as_timestamp(now()) + " + str(deadline_seconds) + " }}"
                )
            if "wait_template" in step:
                step["timeout"] = 0.05
        return Script(
            self.hass,
            cv.SCRIPT_SCHEMA(sequence),
            "Return regression",
            "script",
        )

    async def test_return_moves_phone_queue_to_powered_rocket(self):
        script = self.prepare_return()
        await script.async_run(context=Context())
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][:2], ("music_assistant", "transfer_queue"))
        self.assertEqual(self.calls[0][2]["source_player"], PHONE)
        self.assertEqual(self.calls[0][2]["entity_id"], [ROCKET])
        self.assertTrue(self.calls[0][2]["auto_play"])

    async def test_return_lowers_loud_music_assistant_before_transferring(self):
        script = self.prepare_return()
        self.hass.states.async_set(ROCKET, "idle", {"volume_level": 0.8, "is_volume_muted": False})
        await script.async_run(context=Context())
        self.assertEqual(
            [call[:2] for call in self.calls],
            [("media_player", "volume_set"), ("music_assistant", "transfer_queue")],
        )
        self.assertEqual(self.calls[0][2]["volume_level"], 0.4)
        self.assertEqual(self.calls[0][2]["entity_id"], [ROCKET])

    async def test_return_preserves_quieter_and_zero_volume_levels(self):
        for volume in [0, 0.2, 0.4]:
            with self.subTest(volume=volume):
                self.calls.clear()
                script = self.prepare_return()
                self.hass.states.async_set(
                    ROCKET, "idle", {"volume_level": volume, "is_volume_muted": False}
                )
                await script.async_run(context=Context())
                self.assertEqual(
                    [c[:2] for c in self.calls], [("music_assistant", "transfer_queue")]
                )

    async def test_return_does_not_play_when_volume_is_unknown(self):
        script = self.prepare_return()
        self.hass.states.async_set(ROCKET, "idle")
        await script.async_run(context=Context())
        self.assertEqual(self.calls, [])

    async def test_return_waits_for_volume_confirmation_before_playing(self):
        script = self.prepare_return()
        self.acknowledge_volume = False
        self.hass.states.async_set(ROCKET, "idle", {"volume_level": 0.8, "is_volume_muted": False})
        await script.async_run(context=Context())
        self.assertEqual([c[:2] for c in self.calls], [("media_player", "volume_set")])

    async def test_return_rechecks_headphones_after_adjusting_volume(self):
        script = self.prepare_return()
        self.hass.states.async_set(ROCKET, "idle", {"volume_level": 0.8, "is_volume_muted": False})
        self.volume_hook = lambda: self.hass.states.async_set(
            BLUETOOTH, "1", {"connected_paired_devices": ["WH-1000XM6"]}
        )
        await script.async_run(context=Context())
        self.assertEqual([c[:2] for c in self.calls], [("media_player", "volume_set")])

    async def test_return_caps_and_unmutes_both_levels_before_playback(self):
        script = self.prepare_return()
        self.hass.states.async_set(ROCKET, "idle", {"volume_level": 0.8, "is_volume_muted": True})
        self.hass.states.async_set("number.rocket_speaker_volume", "80", {"muted": True})
        await script.async_run(context=Context())
        self.assertEqual(
            self.timeline,
            [
                ("media_player", "volume_set"),
                ("mqtt", "publish"),
                ("media_player", "volume_mute"),
                ("music_assistant", "transfer_queue"),
            ],
        )
        request = json.loads(self.speaker_commands[0]["payload"])
        self.assertEqual(self.speaker_commands[0]["topic"], "rocket/audio/music/set")
        self.assertEqual(set(request), {"request_id", "expires_at"})
        self.assertFalse(self.speaker_commands[0]["retain"])
        self.assertEqual(float(self.hass.states.get("number.rocket_speaker_volume").state), 50.0)

    async def test_return_preserves_quieter_system_output(self):
        script = self.prepare_return()
        await script.async_run(context=Context())
        self.assertEqual(self.hass.states.get("number.rocket_speaker_volume").state, "35.0")
        self.assertEqual(self.calls[0][:2], ("music_assistant", "transfer_queue"))

    async def test_return_rejects_missing_failed_or_stale_speaker_confirmation(self):
        for behavior in ["missing", "failed", "stale"]:
            with self.subTest(behavior=behavior):
                self.calls.clear()
                script = self.prepare_return()
                self.speaker_acknowledges = behavior != "missing"
                self.speaker_success = behavior != "failed"
                self.speaker_wrong_request = behavior == "stale"
                await script.async_run(context=Context())
                self.assertEqual(self.calls, [])

    async def test_return_rejects_a_matching_success_delivered_after_expiry(self):
        script = self.prepare_return(deadline_seconds=0.1)
        self.speaker_delay = 0.2
        await script.async_run(context=Context())
        self.assertEqual(len(self.speaker_commands), 1)
        self.assertNotIn(("music_assistant", "transfer_queue"), self.timeline)

    async def test_return_rechecks_expiry_after_software_unmute(self):
        script = self.prepare_return(deadline_seconds=0.1)
        self.hass.states.async_set(ROCKET, "idle", {"volume_level": 0.3, "is_volume_muted": True})
        self.unmute_delay = 0.2
        await script.async_run(context=Context())
        self.assertIn(("media_player", "volume_mute"), self.timeline)
        self.assertNotIn(("music_assistant", "transfer_queue"), self.timeline)

    async def test_return_handles_android_pause_on_disconnect(self):
        script = self.prepare_return()
        self.hass.states.async_set(PHONE, "paused")
        await script.async_run(context=Context())
        self.assertEqual(self.calls[0][2]["source_player"], PHONE)

    async def test_return_handles_android_idle_before_bluetooth_disconnect(self):
        script = self.prepare_return()
        self.hass.states.async_set(PHONE, "idle")
        await script.async_run(context=Context())
        self.assertEqual(self.calls[0][2]["source_player"], PHONE)
        self.assertEqual(self.calls[0][2]["entity_id"], [ROCKET])

    async def test_idle_phone_without_recent_headphone_playback_never_transfers(self):
        script = self.prepare_return()
        self.hass.states.async_set(PHONE, "idle")
        self.hass.states.async_set("binary_sensor.music_headphones_playback", "off")
        await script.async_run(context=Context())
        self.assertEqual(self.calls, [])

    async def test_return_requires_home_power_recent_playback_and_available_players(self):
        for entity, state in [
            ("input_boolean.at_home", "off"),
            ("input_boolean.at_home", "unknown"),
            ("binary_sensor.rocket_sensor_power", "off"),
            ("binary_sensor.rocket_sensor_power", "unavailable"),
            ("binary_sensor.music_headphones_playback", "off"),
            (PHONE, "unavailable"),
            (ROCKET, "off"),
            (BLUETOOTH, "unavailable"),
            (BLUETOOTH, "unknown"),
        ]:
            with self.subTest(entity=entity, state=state):
                script = self.prepare_return()
                self.hass.states.async_set(ROCKET, "paused")
                self.hass.states.async_set(entity, state)
                await script.async_run(context=Context())
                self.assertEqual(self.calls, [])

    async def test_return_launches_unavailable_rocket_before_speaker_cap(self):
        script = self.prepare_return()
        self.hass.states.async_set(ROCKET, "unavailable")
        await script.async_run(context=Context())
        self.assertEqual(
            [command["topic"] for command in self.speaker_commands],
            ["rocket/audio/music/launch", "rocket/audio/music/set"],
        )
        self.assertEqual(self.calls[-1][:2], ("music_assistant", "transfer_queue"))

    async def test_return_does_not_launch_rocket_for_an_empty_phone_queue(self):
        script = self.prepare_return()
        self.hass.states.async_set(ROCKET, "unavailable")
        self.queues[PHONE] = 0
        await script.async_run(context=Context())
        self.assertEqual(self.speaker_commands, [])
        self.assertEqual(self.calls, [])

    async def test_return_requires_confirmed_headphone_disconnection(self):
        for attributes in [{}, {"connected_paired_devices": ["WH-1000XM6"]}]:
            script = self.prepare_return()
            self.hass.states.async_set(BLUETOOTH, "1", attributes)
            await script.async_run(context=Context())
            self.assertEqual(self.calls, [])

    async def test_return_does_not_transfer_empty_queue(self):
        script = self.prepare_return()
        self.queues[PHONE] = 0
        await script.async_run(context=Context())
        self.assertEqual(self.calls, [])

    async def test_return_rechecks_headphones_after_fetching_queue(self):
        script = self.prepare_return()
        self.queue_hook = lambda: self.hass.states.async_set(
            BLUETOOTH, "1", {"connected_paired_devices": ["WH-1000XM6"]}
        )
        await script.async_run(context=Context())
        self.assertEqual(self.calls, [])

    async def test_disconnect_trigger_requires_a_real_headphone_removal(self):
        automation = next(
            a for a in PACKAGE["automation"] if a["id"] == "music_headphones_disconnected"
        )
        template = Template(automation["conditions"][0]["value_template"], self.hass)
        connected = State(BLUETOOTH, "1", {"connected_paired_devices": ["WH-1000XM6"]})
        disconnected = State(BLUETOOTH, "0", {"connected_paired_devices": []})
        for before, after, expected in [
            (connected, disconnected, True),
            (None, disconnected, False),
            (connected, State(BLUETOOTH, "unavailable"), False),
            (connected, State(BLUETOOTH, "0"), False),
            (State(BLUETOOTH, "unavailable", connected.attributes), disconnected, False),
            (disconnected, disconnected, False),
            (disconnected, connected, False),
        ]:
            with self.subTest(before=before, after=after):
                self.assertEqual(
                    template.async_render({"trigger": {"from_state": before, "to_state": after}}),
                    expected,
                )

    async def test_idle_then_disconnect_returns_only_within_playback_grace(self):
        self.hass.states.async_set(PHONE, "playing")
        config = deepcopy(PACKAGE["template"])
        config[0]["binary_sensor"][0]["delay_off"] = 0.1
        self.hass.config_entries = ConfigEntries(self.hass, {})
        await self.hass.config_entries.async_initialize()
        dr.async_setup(self.hass)
        await dr.async_load(self.hass)
        await er.async_load(self.hass)
        self.assertTrue(await async_setup_component(self.hass, "template", {"template": config}))
        await self.hass.async_start()
        await self.hass.async_block_till_done()
        sensor = "binary_sensor.music_headphones_playback"
        self.assertEqual(self.hass.states.get(sensor).state, "on")
        self.hass.states.async_set(PHONE, "idle")
        self.hass.states.async_set(BLUETOOTH, "0", {"connected_paired_devices": []})
        await self.hass.async_block_till_done()
        self.assertEqual(self.hass.states.get(sensor).state, "on")
        self.hass.states.async_set("input_boolean.at_home", "on")
        self.hass.states.async_set("binary_sensor.rocket_sensor_power", "on")
        script = Script(
            self.hass,
            cv.SCRIPT_SCHEMA(PACKAGE["script"]["music_headphones_return"]["sequence"]),
            "Disconnect timing regression",
            "script",
        )
        await script.async_run(context=Context())
        self.assertEqual(self.calls[0][2]["source_player"], PHONE)
        self.assertEqual(self.calls[0][2]["entity_id"], [ROCKET])
        self.calls.clear()
        await asyncio.sleep(0.15)
        await self.hass.async_block_till_done()
        self.assertEqual(self.hass.states.get(sensor).state, "off")
        await script.async_run(context=Context())
        self.assertEqual(self.calls, [])

    async def test_unavailable_phone_explains_reconnection(self):
        self.hass.states.async_set(PHONE, "unavailable")
        await self.run_action("resume")
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][0], "notify")
        self.assertIn("reconnect", self.calls[0][2]["message"])


if __name__ == "__main__":
    unittest.main()
