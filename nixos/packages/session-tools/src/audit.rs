use super::*;
use std::collections::{BTreeMap as Map, BTreeSet as Set};

type Owners = Map<PathBuf, Set<&'static str>>;
fn owners() -> Result<Owners> {
  let db = history::open(&userdata()?.join("statev2.sqlite"))?;
  let mut q = db.prepare(
    "SELECT json_extract(payload_json,'$.worktreePath'),
    json_extract(payload_json,'$.pinnedAt') IS NOT NULL, json_extract(payload_json,'$.settledOverride') IS 'settled'
    FROM orchestration_v2_projection_threads WHERE deleted_at IS NULL")?;
  let mut result = Owners::new();
  let mut rows = q.query([])?;
  while let Some(row) = rows.next()? {
    if let Some(path) = row.get::<_, Option<String>>(0)? {
      let path = PathBuf::from(path);
      let state = if row.get(1)? {
        "pinned"
      } else if row.get(2)? {
        "settled"
      } else {
        "unsettled"
      };
      result
        .entry(path.canonicalize().unwrap_or(path))
        .or_default()
        .insert(state);
    }
  }
  Ok(result)
}
fn git(repo: &Path, args: &[&str]) -> Result<String> {
  let result = Command::new("git")
    .args([
      "--no-optional-locks",
      "--no-lazy-fetch",
      "-c",
      "core.fsmonitor=false",
      "-C",
    ])
    .arg(repo)
    .args(args)
    .output()?;
  ensure!(result.status.success(), "git {} failed", args[0]);
  let s = String::from_utf8(result.stdout)?;
  Ok(s.strip_suffix('\n').unwrap_or(&s).to_string())
}

fn storage(repo: &Path) -> Result<Value> {
  let dirs: Vec<_> = [
    "target",
    "artifacts",
    "node_modules",
    "Library",
    ".venv",
    "build",
  ]
  .map(|name| repo.join(name))
  .into_iter()
  .filter(|path| path.is_dir() && !path.is_symlink())
  .collect();
  if dirs.is_empty() {
    return Ok(json!([]));
  }
  let result = Command::new("workstation-tools")
    .args(["storage", "--json", "--"])
    .args(dirs)
    .output()?;
  ensure!(
    result.status.success(),
    "{}",
    String::from_utf8_lossy(&result.stderr)
  );
  Ok(serde_json::from_slice(&result.stdout)?)
}

fn inspect(
  repo: &Path,
  head: &str,
  target: Option<&str>,
  row: &mut Value,
  hold: &mut Vec<&str>,
) -> Result<()> {
  let run = |args: &[&str]| git(repo, args);
  ensure!(
    repo.join(".git").exists() && run(&["rev-parse", "HEAD"])? == head,
    "Checkout changed"
  );
  let dir = PathBuf::from(run(&["rev-parse", "--absolute-git-dir"])?);
  if [
    "MERGE_HEAD",
    "CHERRY_PICK_HEAD",
    "REVERT_HEAD",
    "BISECT_START",
    "rebase-merge",
    "rebase-apply",
    "sequencer",
    "index.lock",
  ]
  .iter()
  .any(|name| dir.join(name).exists())
  {
    hold.push("git-operation");
  }
  let status = run(&[
    "status",
    "--porcelain=v1",
    "-z",
    "--no-renames",
    "--untracked-files=normal",
    "--ignored=matching",
    "--ignore-submodules=none",
  ])?;
  let mut changes = Map::new();
  for item in status.split_terminator('\0') {
    *changes
      .entry(match item.get(..2) {
        Some("??") => "untracked",
        Some("!!") => "ignored",
        _ => "tracked",
      })
      .or_insert(0) += 1;
  }
  hold.extend(changes.keys().copied());
  row["changes"] = json!(changes);
  let count = |base: &str| -> Result<u64> {
    Ok(run(&["rev-list", "--count", head, "--not", base])?.parse()?)
  };
  let outside = count("--remotes")?;
  row["outside_remotes"] = json!(outside);
  if outside > 0 {
    hold.push("local-commits");
  }
  let Some(target) = target else { return Ok(()) };
  let ahead = count(target)?;
  row["ahead"] = json!(ahead);
  let kind = if ahead == 0 {
    "ancestor"
  } else {
    hold.push("diverged-or-ahead");
    let fork = run(&["merge-base", head, target])?;
    let changed = |a: &str, b: &str| -> Result<Set<String>> {
      Ok(
        run(&[
          "diff",
          "--no-ext-diff",
          "--no-renames",
          "--name-only",
          "-z",
          a,
          b,
          "--",
        ])?
        .split_terminator('\0')
        .map(String::from)
        .collect(),
      )
    };
    let paths = changed(&fork, head)?;
    if paths.is_empty() {
      "no-net-change"
    } else if paths.is_disjoint(&changed(head, target)?) {
      "matching-paths"
    } else {
      "differs"
    }
  };
  row["integration"] = json!(kind);
  Ok(())
}

pub fn run(base: &str, repos: Vec<PathBuf>, measure: bool) -> Result<()> {
  let owners = owners()
    .map_err(|e| eprintln!("T3 ownership unavailable: {e}"))
    .ok();
  let mut seen = Set::new();
  let mut failed = false;
  for repo in repos {
    let result = (|| -> Result<()> {
      if !seen.insert(git(
        &repo,
        &["rev-parse", "--path-format=absolute", "--git-common-dir"],
      )?) {
        return Ok(());
      }
      let base_head = git(
        &repo,
        &[
          "rev-parse",
          "--verify",
          "--end-of-options",
          &format!("{base}^{{commit}}"),
        ],
      )
      .ok();
      let entries = git(&repo, &["worktree", "list", "--porcelain", "-z"])?;
      for (i, entry) in entries.split_terminator("\0\0").enumerate() {
        let fields: Map<_, _> = entry
          .split('\0')
          .map(|s| s.split_once(' ').unwrap_or((s, "")))
          .collect();
        let path = PathBuf::from(fields.get("worktree").context("Missing checkout")?);
        let path = path.canonicalize().unwrap_or(path);
        let states = owners
          .as_ref()
          .map(|all| all.get(&path).cloned().unwrap_or_default())
          .unwrap_or(Set::from(["unknown"]));
        let mut hold: Vec<_> = ["locked", "bare", "prunable", "detached"]
          .into_iter()
          .filter(|s| fields.contains_key(s))
          .collect();
        if i == 0 {
          hold.push("primary");
        }
        if env::current_dir()?.starts_with(&path) {
          hold.push("current");
        }
        if states.iter().any(|&s| s != "settled") {
          hold.push("t3");
        }
        if base_head.is_none() {
          failed = true;
          hold.push("unknown-base");
        }
        let branch = fields
          .get("branch")
          .copied()
          .unwrap_or("")
          .trim_start_matches("refs/heads/");
        let mut row = json!({
          "path": path, "branch": branch, "head": fields.get("HEAD"),
          "base": base, "base_head": base_head, "t3": states
        });
        if !fields.contains_key("bare")
          && !fields.contains_key("prunable")
          && let Err(e) = inspect(
            &path,
            fields.get("HEAD").unwrap_or(&""),
            base_head.as_deref(),
            &mut row,
            &mut hold,
          )
        {
          failed = true;
          hold.push("inspection-failed");
          row["error"] = json!(e.to_string());
        }
        if measure && !fields.contains_key("bare") && !fields.contains_key("prunable") {
          match storage(&path) {
            Ok(usage) => row["storage"] = usage,
            Err(e) => {
              failed = true;
              hold.push("storage-unknown");
              row["storage_error"] = json!(e.to_string());
            }
          }
        }
        row["hold"] = json!(hold);
        println!("{row}");
      }
      Ok(())
    })();
    if let Err(e) = result {
      failed = true;
      println!("{}", json!({"repo":repo,"error":e.to_string()}));
    }
  }
  ensure!(!failed, "Incomplete inventory");
  Ok(())
}
