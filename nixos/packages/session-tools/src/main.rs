mod audit;
mod config;
mod dictation;
mod history;
mod keyring;
mod layout;

use anyhow::{Context, Result, bail, ensure};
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
  Merge {
    target: PathBuf,
    template: PathBuf,
  },
  Mcp {
    policy: String,
  },
  Snapshot {
    source: PathBuf,
    target: PathBuf,
  },
  Index,
  BackupMetric {
    timestamp: i64,
  },
  Unlock,
  Layout {
    codes: String,
  },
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
    Action::Merge { target, template } => config::merge(&target, &template),
    Action::Mcp { policy } => config::mcp(&policy),
    Action::Snapshot { source, target } => history::snapshot(&source, &target),
    Action::Index => history::index(),
    Action::BackupMetric { timestamp } => history::report(
      "agent-backup",
      std::collections::BTreeMap::from([(
        "agent_backup_last_success_timestamp_seconds",
        timestamp,
      )]),
    ),
    Action::Unlock => keyring::unlock(),
    Action::Layout { codes } => layout::watch(&codes),
    Action::Dictate { model } => dictation::run(&model),
    Action::Audit {
      base,
      repos,
      storage,
    } => audit::run(&base, repos, storage),
  }
}
