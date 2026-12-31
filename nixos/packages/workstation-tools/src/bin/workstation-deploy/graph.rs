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

pub fn system_file(host: &str) -> String {
  format!("{host}-system")
}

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

fn realize(roots: &Path, hosts: &[String]) -> Result<(Vec<Row>, Row, report::DryRunPlan)> {
  let start = Instant::now();
  let (host_plans, (checks, ck_plan)) = std::thread::scope(|s| -> Result<_> {
    let checks_handle = s.spawn(|| plan("checks"));
    let host_handles: Vec<_> = hosts
      .iter()
      .map(|host| s.spawn(move || plan(host)))
      .collect();
    let mut host_results = Vec::with_capacity(hosts.len());
    for (host, handle) in hosts.iter().zip(host_handles) {
      host_results.push(
        handle
          .join()
          .unwrap_or_else(|_| panic!("Planner for {host} panicked"))?,
      );
    }
    let checks_result = checks_handle.join().expect("Checks planner panicked")?;
    Ok((host_results, checks_result))
  })?;
  let mut combined_plan = ck_plan;
  let mut host_rows = Vec::with_capacity(host_plans.len());
  for (row, dry_run) in host_plans {
    combined_plan.merge(dry_run);
    host_rows.push(row);
  }
  let mut expected: BTreeSet<_> = host_rows
    .iter()
    .chain(std::iter::once(&checks))
    .map(|row| (&row.drv, &row.outputs.out))
    .collect();
  ensure!(expected.len() == host_rows.len() + 1, "Duplicate selection");
  eprintln!("Planning took {:.2?}", start.elapsed());
  report::print_build_plan(&combined_plan);
  let start = Instant::now();
  let bytes = output(
    Command::new("nix")
      .arg("build")
      .args(
        host_rows
          .iter()
          .chain(std::iter::once(&checks))
          .map(|row| format!("{}^out", row.drv)),
      )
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
  Ok((host_rows, checks, combined_plan))
}

pub fn build(netrc: Option<&Path>) -> Result<()> {
  let hosts = super::hosts()?;
  let dir = PathBuf::from(env::var("RUNNER_TEMP")?);
  let roots =
    PathBuf::from(env::var_os("CI_GCROOTS").unwrap_or_else(|| "/nix/var/nix/gcroots".into()));
  fs::create_dir_all(&roots)?;
  for name in hosts
    .iter()
    .map(|host| system_file(host))
    .chain(std::iter::once(cache::EVIDENCE.to_owned()))
  {
    match fs::remove_file(dir.join(name)) {
      Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
      other => other?,
    }
  }
  let (host_rows, checks_row, dry_run) = std::thread::scope(|s| {
    let warmup = netrc.map(|file| s.spawn(|| cache::prefetch(file, &roots, &dir, &hosts)));
    let realized = realize(&roots, &hosts)?;
    if let Some(task) = warmup {
      task.join().expect("Cache prefetch panicked")?;
    }
    Ok::<_, anyhow::Error>(realized)
  })?;
  let delta_pairs: Vec<_> = hosts
    .iter()
    .zip(&host_rows)
    .filter_map(|(host, row)| {
      let prev = fs::canonicalize(roots.join(format!("ci-{host}"))).ok()?;
      Some((
        host.as_str(),
        prev.to_string_lossy().into_owned(),
        row.outputs.out.clone(),
      ))
    })
    .collect();
  if let Err(err) = report::print_deltas(&delta_pairs, Some(&dry_run)) {
    eprintln!("Closure delta unavailable: {err}");
  }
  for (name, row) in hosts
    .iter()
    .map(String::as_str)
    .zip(&host_rows)
    .chain(std::iter::once(("checks", &checks_row)))
  {
    let temp = roots.join(format!("ci-{name}.tmp"));
    if temp.is_symlink() {
      fs::remove_file(&temp)?;
    }
    symlink(&row.outputs.out, &temp)?;
    fs::rename(temp, roots.join(format!("ci-{name}")))?;
  }
  for (host, row) in hosts.iter().zip(&host_rows) {
    fs::write(
      dir.join(system_file(host)),
      format!("{}\n", row.outputs.out),
    )?;
  }
  Ok(())
}
