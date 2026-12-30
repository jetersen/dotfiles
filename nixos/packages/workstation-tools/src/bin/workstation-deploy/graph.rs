use super::{cache, output, report, store_name};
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

fn plan(host: &str) -> Result<(Row, report::DryRunPlan)> {
  let start = Instant::now();
  let (installable, expected) = if host == "checks" {
    (
      ".#ci-checks".to_owned(),
      "-workstation-checks.drv".to_owned(),
    )
  } else {
    (
      format!(".#nixosConfigurations.{host}.config.system.build.toplevel"),
      format!("-nixos-system-{host}-"),
    )
  };
  let cache = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .unwrap_or_else(|| std::env::home_dir().unwrap_or_default().join(".cache"));
  let result = Command::new("nix")
    .arg("build")
    .arg(installable)
    .args(["--no-update-lock-file", "--no-link", "--dry-run", "--json"])
    .env("XDG_CACHE_HOME", cache.join(format!("eval-{host}")))
    .output()
    .context("Starting \"nix\"")?;
  let stderr = String::from_utf8_lossy(&result.stderr);
  if !result.status.success() {
    eprint!("{stderr}");
    ensure!(false, "\"nix\" returned {}", result.status);
  }
  let dry_run = report::parse_dry_run(&stderr);
  let [row]: [Row; 1] = serde_json::from_slice(&result.stdout)?;
  let name = store_name(&row.drv)?;
  ensure!(
    name.ends_with(".drv") && name.contains(&expected),
    "Unexpected {host} plan"
  );
  store_name(&row.outputs.out)?;
  eprintln!("Planning {host} took {:.2?}", start.elapsed());
  Ok((row, dry_run))
}

fn realize(roots: &Path) -> Result<([Row; 3], report::DryRunPlan)> {
  let start = Instant::now();
  let planned = std::thread::scope(|s| -> Result<_> {
    let rocket = s.spawn(|| plan("rocket"));
    let checks = s.spawn(|| plan("checks"));
    Ok([
      plan("framework")?,
      rocket.join().expect("Rocket planner panicked")?,
      checks.join().expect("Checks planner panicked")?,
    ])
  })?;
  let [(framework, fw_plan), (rocket, rk_plan), (checks, ck_plan)] = planned;
  let rows = [framework, rocket, checks];
  let mut combined_plan = fw_plan;
  combined_plan.merge(rk_plan);
  combined_plan.merge(ck_plan);
  let mut expected: BTreeSet<_> = rows
    .iter()
    .map(|row| (&row.drv, &row.outputs.out))
    .collect();
  ensure!(expected.len() == rows.len(), "Duplicate selection");
  eprintln!("Planning took {:.2?}", start.elapsed());
  report::print_build_plan(&combined_plan);
  let start = Instant::now();
  let bytes = output(
    Command::new("nix")
      .arg("build")
      .args(rows.iter().map(|row| format!("{}^out", row.drv)))
      // Inherit the runner's NIX_CONFIG for both bootstrap and graph builds.
      .args(["--no-update-lock-file", "--keep-going", "--out-link"])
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
  Ok((rows, combined_plan))
}

pub fn build(netrc: Option<&Path>) -> Result<()> {
  let dir = PathBuf::from(env::var("RUNNER_TEMP")?);
  let roots =
    PathBuf::from(env::var_os("CI_GCROOTS").unwrap_or_else(|| "/nix/var/nix/gcroots".into()));
  fs::create_dir_all(&roots)?;
  for name in [SYSTEMS[0], SYSTEMS[1], cache::EVIDENCE] {
    match fs::remove_file(dir.join(name)) {
      Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
      other => other?,
    }
  }
  let (rows, dry_run) = std::thread::scope(|s| {
    let warmup = netrc.map(|file| s.spawn(|| cache::prefetch(file, &roots, &dir)));
    let realized = realize(&roots)?;
    if let Some(task) = warmup {
      task.join().expect("Cache prefetch panicked")?;
    }
    Ok::<_, anyhow::Error>(realized)
  })?;
  let delta_pairs: Vec<_> = ["framework", "rocket"]
    .iter()
    .zip(&rows)
    .filter_map(|(host, row)| {
      let prev = fs::canonicalize(roots.join(format!("ci-{host}"))).ok()?;
      Some((
        *host,
        prev.to_string_lossy().into_owned(),
        row.outputs.out.clone(),
      ))
    })
    .collect();
  if let Err(err) = report::print_deltas(&delta_pairs, Some(&dry_run)) {
    eprintln!("Closure delta unavailable: {err}");
  }
  for (row, name) in rows.iter().zip(["framework", "rocket", "checks"]) {
    let temp = roots.join(format!("ci-{name}.tmp"));
    if temp.is_symlink() {
      fs::remove_file(&temp)?;
    }
    symlink(&row.outputs.out, &temp)?;
    fs::rename(temp, roots.join(format!("ci-{name}")))?;
  }
  for (name, row) in [(SYSTEMS[0], &rows[0]), (SYSTEMS[1], &rows[1])] {
    fs::write(dir.join(name), format!("{}\n", row.outputs.out))?;
  }
  Ok(())
}
