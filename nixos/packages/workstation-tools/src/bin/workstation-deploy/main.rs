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
  path::PathBuf,
  process::{Command, Stdio},
};

const HOSTS: [&str; 2] = ["framework", "rocket"];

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
