mod cache;
mod generations;
mod graph;
mod mqtt;
mod report;
mod selection;
mod upgrade;

use anyhow::{Context, Result, ensure};
use clap::Parser;
use std::{
  collections::BTreeSet,
  env,
  path::PathBuf,
  process::{Command, Stdio},
};

const DEFAULT_HOSTS: &str = match option_env!("DOTFILES_HOSTS") {
  Some(value) => value,
  None => "framework,rocket",
};
const DEFAULT_MQTT_HOSTS: &str = match option_env!("DOTFILES_MQTT_HOSTS") {
  Some(value) => value,
  None => DEFAULT_HOSTS,
};

pub fn parse_hosts(raw: &str, allow_empty: bool) -> Result<Vec<String>> {
  let mut seen = BTreeSet::new();
  let mut hosts = Vec::new();
  for entry in raw.split(',') {
    let host = entry.trim();
    if host.is_empty() {
      continue;
    }
    ensure!(
      host
        .bytes()
        .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-'),
      "Invalid host name: {host}"
    );
    ensure!(seen.insert(host.to_owned()), "Duplicate host name: {host}");
    hosts.push(host.to_owned());
  }
  ensure!(
    allow_empty || !hosts.is_empty(),
    "No deployment hosts configured"
  );
  Ok(hosts)
}

pub fn hosts() -> Result<Vec<String>> {
  let raw = env::var("DOTFILES_HOSTS").unwrap_or_else(|_| DEFAULT_HOSTS.to_owned());
  parse_hosts(&raw, false)
}

pub fn mqtt_hosts() -> Result<Vec<String>> {
  let raw = env::var("DOTFILES_MQTT_HOSTS").unwrap_or_else(|_| DEFAULT_MQTT_HOSTS.to_owned());
  parse_hosts(&raw, true)
}

#[derive(Parser)]
enum Action {
  Graph {
    #[arg(long)]
    netrc: Option<PathBuf>,
  },
  Notify,
  Prune {
    #[arg(long, required_unless_present = "dry_run")]
    nix_env: Option<PathBuf>,
    #[arg(long)]
    dry_run: bool,
  },
  Upgrade(upgrade::Options),
  Publish(cache::Options),
  Extras(cache::Options),
  Refresh(cache::Options),
  Verify {
    #[arg(long)]
    netrc: PathBuf,
    #[arg(required = true)]
    paths: Vec<String>,
  },
  Diff {
    old: PathBuf,
    new: PathBuf,
  },
}

fn output(cmd: &mut Command) -> Result<Vec<u8>> {
  let result = cmd
    .stderr(Stdio::inherit())
    .output()
    .with_context(|| format!("Starting {:?}", cmd.get_program()))?;
  ensure!(
    result.status.success(),
    "{:?} returned {}",
    cmd.get_program(),
    result.status
  );
  Ok(result.stdout)
}

fn store_name(path: &str) -> Result<&str> {
  let name = path
    .strip_prefix("/nix/store/")
    .context("Expected store path")?;
  let (hash, suffix) = name.split_once('-').context("Missing store name")?;
  ensure!(
    hash.len() == 32
      && hash
        .bytes()
        .all(|b| b"0123456789abcdfghijklmnpqrsvwxyz".contains(&b))
      && !suffix.is_empty()
      && suffix
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b"+-._?=".contains(&b)),
    "Invalid store path: {path}"
  );
  Ok(name)
}

fn main() -> Result<()> {
  match Action::parse() {
    Action::Graph { netrc } => graph::build(netrc.as_deref()),
    Action::Notify => mqtt::notify(),
    Action::Prune { nix_env, dry_run } => generations::prune(nix_env, dry_run),
    Action::Upgrade(options) => options.run(),
    Action::Extras(options) => options.extras(),
    Action::Publish(options) => options.publish(),
    Action::Refresh(options) => options.refresh(),
    Action::Verify { netrc, paths } => cache::verify(&netrc, paths),
    Action::Diff { old, new } => report::diff(&old, &new),
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn parses_dynamic_host_lists() -> Result<()> {
    assert_eq!(
      parse_hosts("framework, rocket, minisforum", false)?,
      vec!["framework", "rocket", "minisforum"]
    );
    assert!(parse_hosts("", true)?.is_empty());
    assert!(parse_hosts("", false).is_err());
    assert!(parse_hosts("rocket,rocket", false).is_err());
    assert!(parse_hosts("Bad_Host", false).is_err());
    Ok(())
  }
}
