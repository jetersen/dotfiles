// Forgejo supplies only a hint. The trusted system itself must identify the
// host and pinned revision before it can replace local flake evaluation.
use super::{cache, store_name};
use anyhow::{Context, Result, ensure};
use reqwest::blocking::Client;
use serde_json::Value;
use std::{fs, io::Read, path::Path, time::Duration};

const API: &str = "https://forgejo.jetersen.dev/api/v1/repos/jetersen/dotfiles/actions";

fn from_log(log: &str, rev: &str, host: &str) -> Result<Option<String>> {
  let prefix = format!("deployment-v1 {rev} {host} ");
  let mut matches = log
    .lines()
    .filter_map(|line| line.split_once(' ')?.1.strip_prefix(&prefix));
  let Some(path) = matches.next() else {
    return Ok(None);
  };
  ensure!(matches.next().is_none(), "Ambiguous system selection");
  ensure!(
    !path.ends_with(".drv")
      && store_name(path)?[32..].starts_with(&format!("-nixos-system-{host}-")),
    "Wrong system name"
  );
  Ok(Some(path.to_owned()))
}

fn lookup(rev: &str, host: &str) -> Result<String> {
  let client = Client::builder()
    .https_only(true)
    .timeout(Duration::from_secs(3))
    .build()?;
  let get = |suffix: &str| {
    client
      .get(format!("{API}/{suffix}"))
      .send()?
      .error_for_status()
  };
  let runs: Value = get(&format!("runs?page=1&limit=10&head_sha={rev}"))?.json()?;
  let id = runs["workflow_runs"]
    .as_array()
    .context("Missing runs")?
    .iter()
    .find(|r| {
      r["commit_sha"] == rev
        && r["workflow_id"] == "nixos.yaml"
        && matches!(r["event"].as_str(), Some("push" | "workflow_dispatch"))
        && r["prettyref"] == "main"
        && !matches!(
          r["status"].as_str(),
          Some("failure" | "cancelled" | "skipped")
        )
        && !matches!(
          r["conclusion"].as_str(),
          Some("failure" | "cancelled" | "skipped")
        )
    })
    .and_then(|r| r["id"].as_u64())
    .context("No matching main build")?;
  let jobs: Vec<Value> = get(&format!("runs/{id}/jobs"))?.json()?;
  let job = jobs
    .iter()
    .find(|j| j["name"] == "build" && j["run_id"] == id)
    .and_then(|j| j["id"].as_u64())
    .context("Missing deployment job")?;
  // The runner can publish MQTT before Forgejo flushes the latest log chunk.
  published_system(
    rev,
    host,
    || {
      let mut log = String::new();
      get(&format!("jobs/{job}/logs"))?
        .take(8 << 20)
        .read_to_string(&mut log)?;
      Ok(log)
    },
    std::thread::sleep,
  )
}

fn published_system(
  rev: &str,
  host: &str,
  mut fetch: impl FnMut() -> Result<String>,
  mut sleep: impl FnMut(Duration),
) -> Result<String> {
  for delay in [0, 250, 500, 1000, 2000] {
    if delay > 0 {
      sleep(Duration::from_millis(delay));
    }
    if let Some(path) = from_log(&fetch()?, rev, host)? {
      if delay > 0 {
        println!("Found published system after retrying Forgejo logs");
      }
      return Ok(path);
    }
  }
  anyhow::bail!("No published system after five log reads")
}

pub fn matches(system: &Path, rev: &str, host: &str) -> bool {
  fs::read_to_string(system.join("deployment-id")).is_ok_and(|id| id == format!("{rev} {host}\n"))
}

pub fn stage(
  rev: &str,
  host: &str,
  root: &Path,
  nix: impl Fn(&[&str]) -> Result<String>,
) -> Result<String> {
  let target = lookup(rev, host)?;
  nix(&[
    "build",
    "--out-link",
    root.to_str().context("Invalid root")?,
    &target,
  ])?;
  ensure!(
    root.canonicalize()? == Path::new(&target),
    "Unexpected system path"
  );
  // Rocket builds locally, so its local database may lack Attic's signature.
  nix(&[
    "store",
    "verify",
    "--sigs-needed",
    "1",
    "--substituter",
    cache::PRIVATE.trim_end_matches('/'),
    &target,
  ])?;
  ensure!(matches(root, rev, host), "Signed system identity mismatch");
  Ok(target)
}

#[test]
fn only_exact_unambiguous_systems() -> Result<()> {
  let path = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-rocket-26.11";
  let line = format!("time deployment-v1 abc rocket {path}\n");
  assert_eq!(from_log(&line, "abc", "rocket")?.as_deref(), Some(path));
  let stale = line.replace("abc", "xyz");
  let mut logs = [stale.clone(), line.clone()].into_iter();
  let mut waited = Duration::ZERO;
  assert_eq!(
    published_system(
      "abc",
      "rocket",
      || Ok(logs.next().unwrap()),
      |d| waited += d
    )?,
    path
  );
  assert_eq!(waited, Duration::from_millis(250));
  let mut reads = 0;
  assert!(
    published_system(
      "abc",
      "rocket",
      || {
        reads += 1;
        Ok(stale.clone())
      },
      |_| {}
    )
    .is_err()
  );
  assert_eq!(reads, 5);
  for invalid in [
    line.repeat(2),
    line.replace("rocket-", "framework-"),
    line.replace("26.11", "../bad"),
  ] {
    assert!(
      published_system(
        "abc",
        "rocket",
        || Ok(invalid.clone()),
        |_| panic!("invalid hint retried")
      )
      .is_err()
    );
  }
  let dir = tempfile::tempdir()?;
  assert!(!matches(dir.path(), "abc", "rocket"));
  fs::write(dir.path().join("deployment-id"), "abc rocket\n")?;
  assert!(matches(dir.path(), "abc", "rocket"));
  assert!(!matches(dir.path(), "abcd", "rocket"));
  assert!(!matches(dir.path(), "abc", "framework"));
  Ok(())
}
