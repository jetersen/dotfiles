import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from contextlib import closing
from pathlib import Path


AUDIT = Path(sys.argv.pop(1)).resolve()


class WorktreeAuditTests(unittest.TestCase):
  def setUp(self):
    root = tempfile.TemporaryDirectory()
    self.addCleanup(root.cleanup)
    self.home = Path(root.name).resolve()
    self.repo = self.home / "main checkout"
    self.link = self.home / "linked checkout"
    self.repo.mkdir()
    self.env = dict(os.environ, HOME=str(self.home), T3CODE_HOME=str(self.home),
                    GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
    self.git("init", "-b", "main")
    self.git("config", "user.name", "Test")
    self.git("config", "user.email", "test@example.invalid")
    (self.repo / ".gitignore").write_text("ignored\n")
    self.git("add", ".gitignore")
    self.git("commit", "-m", "initial")
    self.git("update-ref", "refs/remotes/origin/main", "HEAD")
    self.git("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
    self.git("worktree", "add", "-b", "feature", str(self.link))
    self.db = self.home / "userdata/statev2.sqlite"
    self.db.parent.mkdir()
    with closing(sqlite3.connect(self.db)) as db:
      db.execute("CREATE TABLE orchestration_v2_projection_threads(payload_json, deleted_at)")

  def git(self, *args, cwd=None):
    return subprocess.check_output(["git", *args], cwd=cwd or self.repo, env=self.env,
                                   stderr=subprocess.PIPE)

  def audit(self, *args, code=0):
    result = subprocess.run([AUDIT, *args], cwd=self.repo, env=self.env, capture_output=True)
    self.assertEqual(result.returncode, code, result.stderr)
    return [json.loads(line) for line in result.stdout.splitlines()]

  def test_dirty_and_ignored_content_is_preserved(self):
    (self.link / "ignored").write_text("local data")
    (self.link / "new\nfile").touch()
    (self.link / ".gitignore").write_text("ignored\nmore\n")
    index = Path(os.fsdecode(self.git("rev-parse", "--git-path", "index", cwd=self.link)).strip())
    before = index.read_bytes()
    primary, linked = self.audit(self.link, self.repo)
    self.assertIn("primary", primary["hold"])
    self.assertIn("current", primary["hold"])
    self.assertEqual(linked["changes"], {"tracked": 1, "untracked": 1, "ignored": 1})
    self.assertEqual(set(linked["hold"]), set(linked["changes"]))
    self.assertEqual(index.read_bytes(), before)
    self.assertTrue((self.link / "new\nfile").exists())
    self.assertEqual((self.link / "ignored").read_text(), "local data")

  def test_pinned_and_unsettled_threads_protect_merged_checkout(self):
    with closing(sqlite3.connect(self.db)) as db:
      for state in ({"pinnedAt": "yesterday", "settledOverride": "settled"}, {}):
        data = json.dumps(dict(state, worktreePath=str(self.link)))
        db.execute("INSERT INTO orchestration_v2_projection_threads VALUES (?, NULL)", (data,))
      db.commit()
    _, linked = self.audit()
    self.assertEqual(linked["t3"], ["pinned", "unsettled"])
    self.assertIn("t3", linked["hold"])

  def test_incomplete_merge_with_clean_index(self):
    self.git("commit", "--allow-empty", "-m", "empty")
    self.git("merge", "--no-ff", "--no-commit", "main", cwd=self.link)
    _, linked = self.audit()
    self.assertFalse(linked["changes"])
    self.assertIn("git-operation", linked["hold"])

  def test_incompatible_t3_schema_is_unknown(self):
    with closing(sqlite3.connect(self.db)) as db:
      db.execute("DROP TABLE orchestration_v2_projection_threads")
    _, linked = self.audit()
    self.assertEqual(linked["t3"], ["unknown"])
    self.assertIn("t3", linked["hold"])

  def test_squash_is_evidence_only(self):
    for name in ("alpha", "beta"):
      (self.link / name).touch()
      self.git("add", name, cwd=self.link)
      self.git("commit", "-m", name, cwd=self.link)
    _, linked = self.audit()
    self.assertEqual(linked["integration"], "differs")
    self.assertEqual(linked["outside_remotes"], 2)
    self.git("merge", "--squash", "feature")
    (self.repo / "unrelated").touch()
    self.git("add", "unrelated")
    self.git("commit", "-m", "squash")
    _, linked = self.audit("--base", "main")
    self.assertEqual(linked["integration"], "matching-paths")
    self.assertIn("local-commits", linked["hold"])

  def test_missing_metadata_and_detached_locked_checkout(self):
    self.db.unlink()
    self.git("switch", "--detach", cwd=self.link)
    self.git("worktree", "lock", str(self.link))
    _, linked = self.audit("--base", "missing", code=1)
    self.assertTrue({"detached", "locked", "t3", "unknown-base"} <= set(linked["hold"]))
    self.assertFalse(self.db.exists())

  def test_rebased_changes_can_match_without_shared_history_at_the_tip(self):
    (self.link / "feature").write_text("feature")
    self.git("add", "feature", cwd=self.link)
    self.git("commit", "-m", "feature", cwd=self.link)
    self.git("commit", "--allow-empty", "-m", "new base")
    self.git("cherry-pick", "feature")
    self.git("update-ref", "refs/remotes/origin/main", "HEAD")
    _, linked = self.audit()
    self.assertEqual(linked["integration"], "matching-paths")
    self.assertIn("diverged-or-ahead", linked["hold"])
    self.git("revert", "--no-edit", "HEAD")
    _, linked = self.audit("--base", "main")
    self.assertEqual(linked["integration"], "differs")

  def test_failed_repo_does_not_hide_other_checkouts(self):
    error, _, linked = self.audit(self.home / "missing", self.repo, code=1)
    self.assertIn("error", error)
    self.assertEqual(linked["integration"], "ancestor")
    self.assertEqual(linked["hold"], [])


if __name__ == "__main__":
  unittest.main()
