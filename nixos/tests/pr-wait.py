import runpy
import unittest
from unittest.mock import Mock, patch


Watcher = runpy.run_path("babysit-pr/scripts/pr-wait")["Watcher"]


class PullRequestWaitTests(unittest.TestCase):
  def setUp(self):
    with patch.object(Watcher, "load", return_value=None):
      self.watcher = Watcher("owner/repo", 1, "green", 20)
    self.watcher.required = set()
    self.watcher.save = Mock()
    self.watcher.say = Mock()
    self.pr = {
      "state": "OPEN", "headRefOid": "first", "baseRefName": "main",
      "isDraft": False, "reviewDecision": None, "latestOpinionatedReviews": {"nodes": []},
      "mergeStateStatus": "CLEAN", "viewer": "me",
      "comments": {"nodes": []}, "reviews": {"nodes": []}, "reviewThreads": {"nodes": []},
    }
    self.watcher.fetch_pr = Mock(return_value=self.pr)
    self.watcher.fetch_checks = Mock(return_value={})

  def assert_exit(self, code, message):
    with self.assertRaises(SystemExit) as result:
      self.watcher.poll()
    self.assertEqual(result.exception.code, code)
    self.assertIn(message, self.watcher.say.call_args.args[0])

  def test_ready_without_a_review_service(self):
    self.watcher.until = "ready"
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    self.watcher.poll()
    self.assert_exit(0, "ready on first")

  def test_optional_bot_cannot_delay_or_block_ready(self):
    self.watcher.until = "ready"
    self.watcher.fetch_checks.return_value = {
      "build": {"bucket": "pass"}, "Greptile": {"bucket": "pending"},
      "Macroscope": {"bucket": "fail"}, "CodeRabbit": {"bucket": "pending"},
    }
    self.watcher.poll()
    self.assert_exit(0, "ready on first")

  def test_required_bot_check_still_gates(self):
    self.watcher.until = "ready"
    self.watcher.required = {"Greptile"}
    self.watcher.fetch_checks.return_value = {"Greptile": {"bucket": "fail", "link": "url"}}
    self.assert_exit(1, "required check failed: Greptile")

  def test_clean_pr_with_review_required_returns_for_exemption_check(self):
    self.watcher.until = "ready"
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    self.pr["reviewDecision"] = "REVIEW_REQUIRED"
    self.watcher.poll()
    self.assert_exit(1, "check team exemptions on main")

  def test_approval_without_bots_is_enough(self):
    self.watcher.until = "ready"
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    self.pr["reviewDecision"] = "APPROVED"
    self.watcher.poll()
    self.assert_exit(0, "ready on first")

  def test_human_changes_requested_even_without_branch_protection(self):
    self.watcher.until = "ready"
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    self.pr["latestOpinionatedReviews"]["nodes"] = [
      {"state": "CHANGES_REQUESTED", "author": {"__typename": "User"}},
    ]
    self.watcher.poll()
    self.assert_exit(1, "changes requested")

  def test_empty_polls_on_same_head_require_attention(self):
    self.watcher.poll()
    self.pr["headRefOid"] = "second"
    self.watcher.poll()
    self.assert_exit(1, "no CI checks")

  def test_required_check_can_register_late(self):
    self.watcher.required = {"build"}
    self.watcher.poll()
    self.watcher.poll()
    self.watcher.fetch_checks.return_value = {"build": {"bucket": "pass"}}
    self.watcher.poll()
    self.assert_exit(0, "green on first")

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
      self.assert_exit(1, "required checks missing on second: deploy")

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


if __name__ == "__main__":
  unittest.main()
