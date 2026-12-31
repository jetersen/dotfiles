mod audit;
mod config;
mod dictation;
mod history;
mod hygiene;
mod keyring;

use anyhow::{Context, Result, ensure};
use clap::Parser;
use serde_json::{Value, json};
use std::{
  env, fs,
  io::Write,
  path::{Path, PathBuf},
  process::Command,
  time::Duration,
};

#[derive(Parser)]
enum Action {
  Mcp {
    policy: String,
  },
  Snapshot {
    source: PathBuf,
    target: PathBuf,
  },
  BackupMetric {
    #[arg(long)]
    host: Option<String>,
    timestamp: i64,
  },
  Unlock,
  Dictate {
    model: PathBuf,
  },
  Audit {
    /// Measure common build and dependency directories in each checkout.
    #[arg(long)]
    storage: bool,
    #[arg(long, default_value = "refs/remotes/origin/HEAD")]
    base: String,
    #[arg(default_value = ".")]
    repos: Vec<PathBuf>,
  },
  Hygiene {
    /// Emit structured JSON output.
    #[arg(long)]
    json: bool,
    /// Exit non-zero if any hygiene issues are found.
    #[arg(long)]
    check: bool,
  },
}

fn home() -> Result<PathBuf> {
  Ok(env::var("HOME")?.into())
}
fn userdata() -> Result<PathBuf> {
  Ok(
    env::var_os("T3CODE_HOME")
      .map(PathBuf::from)
      .unwrap_or(home()?.join(".t3"))
      .join("userdata"),
  )
}
fn atomic(path: &Path, bytes: &[u8]) -> Result<()> {
  let dir = path.parent().context("missing parent")?;
  fs::create_dir_all(dir)?;
  let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
  tmp.write_all(bytes)?;
  tmp.as_file().sync_all()?;
  tmp.persist(path)?;
  Ok(())
}
fn main() -> Result<()> {
  rustix::process::umask(rustix::fs::Mode::from_raw_mode(0o077));
  match Action::parse() {
    Action::Mcp { policy } => config::mcp(&policy),
    Action::Snapshot { source, target } => history::snapshot(&source, &target),
    Action::BackupMetric { host, timestamp } => history::report(
      "agent-backup",
      host.as_deref(),
      std::collections::BTreeMap::from([(
        "agent_backup_last_success_timestamp_seconds",
        timestamp,
      )]),
    ),
    Action::Unlock => keyring::unlock(),
    Action::Dictate { model } => dictation::run(&model),
    Action::Audit {
      base,
      repos,
      storage,
    } => audit::run(&base, repos, storage),
    Action::Hygiene { json, check } => hygiene::run(json, check),
  }
}
