use anyhow::{Context, Result, ensure};
use std::{
  fs,
  path::{Path, PathBuf},
  process::Command,
  time::{Duration, SystemTime},
};

const PROFILES: &str = "/nix/var/nix/profiles";
const CURRENT: &str = "/run/current-system";
const BOOTED: &str = "/run/booted-system";

fn generations(dir: &Path) -> Result<Vec<(u64, PathBuf)>> {
  let mut entries = Vec::new();
  for item in fs::read_dir(dir)? {
    let entry = item?;
    if let Some(n) = entry.file_name().to_str().and_then(|s| {
      s.strip_prefix("system-")?
        .strip_suffix("-link")?
        .parse::<u64>()
        .ok()
    }) {
      ensure!(
        entry.file_type()?.is_symlink() && entry.file_name() == format!("system-{n}-link").as_str(),
        "Invalid generation link"
      );
      entries.push((n, entry.path()));
    }
  }
  entries.sort_unstable_by_key(|a| std::cmp::Reverse(a.0));
  Ok(entries)
}

pub fn installed() -> Result<Vec<String>> {
  let mut roots = vec![PathBuf::from(CURRENT), PathBuf::from(BOOTED)];
  roots.extend(
    generations(Path::new(PROFILES))?
      .into_iter()
      .map(|(_, path)| path),
  );
  let mut roots = roots
    .into_iter()
    .map(|path| Ok(path.canonicalize()?.to_string_lossy().into_owned()))
    .collect::<Result<Vec<_>>>()?;
  roots.sort();
  roots.dedup();
  Ok(roots)
}

fn expired(dir: &Path, current: &Path, booted: &Path, now: SystemTime) -> Result<Vec<u64>> {
  let protected = [
    dir.join("system").canonicalize()?,
    current.canonicalize()?,
    booted.canonicalize()?,
  ];
  let cutoff = now - Duration::from_secs(7 * 86400);
  let mut expired = Vec::new();
  for (index, (n, link)) in generations(dir)?.into_iter().enumerate() {
    let target = link.canonicalize()?;
    if index >= 5 && link.symlink_metadata()?.modified()? < cutoff && !protected.contains(&target) {
      expired.push(n);
    }
  }
  Ok(expired)
}

pub fn prune(nix_env: Option<PathBuf>, dry_run: bool) -> Result<()> {
  let dir = Path::new(PROFILES);
  let ids = expired(
    dir,
    Path::new(CURRENT),
    Path::new(BOOTED),
    SystemTime::now(),
  )?;
  println!("Expired system generations: {ids:?}");
  apply(dir, nix_env, dry_run, &ids)
}

fn apply(dir: &Path, nix_env: Option<PathBuf>, dry_run: bool, ids: &[u64]) -> Result<()> {
  if dry_run || ids.is_empty() {
    return Ok(());
  }
  let status = Command::new(nix_env.context("Missing nix-env for generation deletion")?)
    .arg("--profile")
    .arg(dir.join("system"))
    .arg("--delete-generations")
    .args(ids.iter().map(u64::to_string))
    .status()?;
  ensure!(status.success(), "nix-env failed");
  Ok(())
}

#[test]
fn protects_recent_selected_rolled_back_and_booted() -> Result<()> {
  use std::os::unix::fs::symlink;
  let temp = tempfile::tempdir()?;
  let dir = temp.path();
  let current = dir.join("current");
  let booted = dir.join("booted");
  for n in 1..=12 {
    fs::create_dir(dir.join(n.to_string()))?;
    symlink(n.to_string(), dir.join(format!("system-{n}-link")))?;
  }
  symlink("1", dir.join("system"))?;
  symlink("2", &current)?;
  symlink("3", &booted)?;
  symlink("missing", dir.join("home-manager-1-link"))?;
  let now = SystemTime::now();
  assert!(expired(dir, &current, &booted, now)?.is_empty());
  let later = now + Duration::from_secs(8 * 86400);
  let ids = expired(dir, &current, &booted, later)?;
  assert_eq!(ids, [7, 6, 5, 4]);
  apply(dir, Some(dir.join("missing-nix-env")), true, &ids)?;
  assert!(apply(dir, None, false, &ids).is_err());
  fs::remove_dir(dir.join("6"))?;
  assert!(expired(dir, &current, &booted, later).is_err());
  fs::create_dir(dir.join("6"))?;
  fs::remove_file(&booted)?;
  assert!(expired(dir, &current, &booted, later).is_err());
  Ok(())
}
