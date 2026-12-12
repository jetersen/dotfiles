import runpy
import unittest
from pathlib import Path
from unittest.mock import Mock, patch


script = Path(__file__).resolve().parents[1] / "nixos/assets/skills/babysit-pr/scripts/pr-wait"
Watcher = runpy.run_path(str(script))["Watcher"]


class PullRequestWaitTests(unittest.TestCase):
  def setUp(self):
    with patch.object(Watcher, "load", return_value=None):
      self.watcher = Watcher("owner/repo", 1, "green", 20)
    self.watcher.required = set()
    self.watcher.save = Mock()
    self.watcher.say = Mock()
    self.pr = {
      "state": "OPEN", "headRefOid": "first", "baseRefName": "main",
      "mergeStateStatus": "CLEAN", "viewer": "me",
      "comments": {"nodes": []}, "reviews": {"nodes": []}, "reviewThreads": {"nodes": []},
    }
    self.watcher.fetch_pr = Mock(return_value=self.pr)
    self.watcher.fetch_checks = Mock(return_value={})

  def test_empty_polls_on_same_head_require_attention(self):
    self.watcher.poll()
    self.pr["headRefOid"] = "second"
    self.watcher.poll()
    with self.assertRaises(SystemExit) as result:
      self.watcher.poll()
    self.assertEqual(result.exception.code, 1)
    self.assertIn("no CI checks", self.watcher.say.call_args.args[0])

  def test_required_check_can_register_late(self):
    self.watcher.required = {"build"}
    self.watcher.poll()
    self.watcher.poll()
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    self.watcher.poll()
    with self.assertRaises(SystemExit) as result:
      self.watcher.poll()
    self.assertEqual(result.exception.code, 0)

  def test_review_only_watch_keeps_listening(self):
    self.watcher.until = "any-change"
    self.watcher.poll()
    self.watcher.poll()
    self.watcher.say.assert_not_called()

  def test_missing_check_timeout_restarts_on_push(self):
    self.watcher.required = {"build", "deploy"}
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    with patch("time.monotonic") as clock:
      clock.return_value = 0
      self.watcher.poll()
      self.pr["headRefOid"] = "second"
      clock.return_value = 300
      self.watcher.poll()
      clock.return_value = 600
      with self.assertRaises(SystemExit) as result:
        self.watcher.poll()
    self.assertEqual(result.exception.code, 1)
    self.assertIn("required checks missing on second: deploy", self.watcher.say.call_args.args[0])

  def test_registered_pending_check_has_no_runtime_limit(self):
    self.watcher.required = {"build"}
    with patch("time.monotonic") as clock:
      clock.return_value = 0
      self.watcher.poll()
      self.watcher.fetch_checks.return_value = {"build": {"bucket": "pending"}}
      clock.return_value = 600
      self.watcher.poll()
      self.watcher.poll()
    self.watcher.say.assert_not_called()
