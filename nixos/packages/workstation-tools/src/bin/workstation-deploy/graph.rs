use super::{cache, output, store_name};
use anyhow::{Context, Result, ensure};
use serde::Deserialize;
use std::{
  collections::BTreeSet,
  env, fs,
  os::unix::fs::symlink,
  path::{Path, PathBuf},
  process::Command,
  time::Instant,
};

pub const SYSTEMS: [&str; 2] = ["framework-system", "rocket-system"];
pub const EXTRAS: &str = "ci-extras";

#[derive(Deserialize)]
struct Row {
  #[serde(rename = "drvPath")]
  drv: String,
  outputs: Output,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Output {
  out: String,
}

fn plan(host: &str, extras: &[&str]) -> Result<Vec<Row>> {
  let cache = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .unwrap_or_else(|| std::env::home_dir().unwrap_or_default().join(".cache"));
  let bytes = output(
    Command::new("nix")
      .arg("build")
      .arg(format!(
        ".#nixosConfigurations.{host}.config.system.build.toplevel"
      ))
      .args(extras)
      .args(["--no-update-lock-file", "--no-link", "--dry-run", "--json"])
      .env("XDG_CACHE_HOME", cache.join(format!("eval-{host}"))),
  )?;
  let rows: Vec<Row> = serde_json::from_slice(&bytes)?;
  ensure!(
    rows.len() == extras.len() + 1 && rows[0].drv.contains(&format!("-nixos-system-{host}-")),
    "Unexpected {host} plan"
  );
  for row in &rows {
    ensure!(
      store_name(&row.drv)?.ends_with(".drv"),
      "Expected derivation"
    );
    store_name(&row.outputs.out)?;
  }
  Ok(rows)
}

fn realize(roots: &Path) -> Result<[Row; 4]> {
  let start = Instant::now();
  let (framework, rocket) = std::thread::scope(|s| {
    let peer = s.spawn(|| plan("rocket", &[]));
    (
      plan("framework", &[".#ci-checks", ".#ci-extras"]),
      peer.join().expect("Rocket planner panicked"),
    )
  });
  let [framework, checks, extras] = framework?
    .try_into()
    .ok()
    .context("Incomplete framework plan")?;
  let [rocket] = rocket?.try_into().ok().context("Incomplete rocket plan")?;
  let rows = [framework, rocket, checks, extras];
  let mut expected: BTreeSet<_> = rows
    .iter()
    .map(|row| (&row.drv, &row.outputs.out))
    .collect();
  ensure!(expected.len() == rows.len(), "Duplicate selection");
  eprintln!("Planning took {:.2?}", start.elapsed());
  let start = Instant::now();
  let bytes = output(
    Command::new("nix")
      .arg("build")
      .args(rows.iter().map(|row| format!("{}^out", row.drv)))
      .args([
        "--no-update-lock-file",
        "--keep-going",
        "--max-jobs",
        "2",
        "--cores",
        "4",
        "--out-link",
      ])
      .arg(roots.join("ci-build-graph"))
      .arg("--json"),
  )?;
  let actual: Vec<Row> = serde_json::from_slice(&bytes)?;
  ensure!(
    actual.len() == expected.len()
      && actual
        .iter()
        .all(|row| expected.remove(&(&row.drv, &row.outputs.out))),
    "Realization differs from plan"
  );
  eprintln!("Realization took {:.2?}", start.elapsed());
  Ok(rows)
}

pub fn build(netrc: Option<&Path>) -> Result<()> {
  let dir = PathBuf::from(env::var("RUNNER_TEMP")?);
  let roots =
    PathBuf::from(env::var_os("CI_GCROOTS").unwrap_or_else(|| "/nix/var/nix/gcroots".into()));
  fs::create_dir_all(&roots)?;
  for name in [SYSTEMS[0], SYSTEMS[1], EXTRAS, cache::EVIDENCE] {
    match fs::remove_file(dir.join(name)) {
      Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
      other => other?,
    }
  }
  let rows = std::thread::scope(|s| {
    let warmup = netrc.map(|file| s.spawn(|| cache::prefetch(file, &roots, &dir)));
    let rows = realize(&roots)?;
    if let Some(task) = warmup {
      task.join().expect("Cache prefetch panicked")?;
    }
    Ok::<_, anyhow::Error>(rows)
  })?;
  for (row, name) in rows.iter().zip(["framework", "rocket", "checks", "extras"]) {
    let temp = roots.join(format!("ci-{name}.tmp"));
    if temp.is_symlink() {
      fs::remove_file(&temp)?;
    }
    symlink(&row.outputs.out, &temp)?;
    fs::rename(temp, roots.join(format!("ci-{name}")))?;
  }
  for (name, row) in [
    (SYSTEMS[0], &rows[0]),
    (SYSTEMS[1], &rows[1]),
    (EXTRAS, &rows[3]),
  ] {
    fs::write(dir.join(name), format!("{}\n", row.outputs.out))?;
  }
  Ok(())
}
