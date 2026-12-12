use anyhow::{Context, Result, ensure};
use clap::Parser;
use serde::Serialize;
use std::{
  env,
  path::{Path, PathBuf},
  process::Command,
};

#[derive(Parser)]
enum Action {
  /// Report cache sizes without deleting anything. Supply paths to override the defaults.
  Storage {
    #[arg(long)]
    json: bool,
    paths: Vec<PathBuf>,
  },
}

#[derive(Serialize)]
struct Usage {
  path: PathBuf,
  allocated_bytes: u64,
  exclusive_bytes: Option<u64>,
}

fn measure(path: &Path) -> Result<Usage> {
  ensure!(path.symlink_metadata()?.is_dir(), "expected a directory");
  let du = Command::new("du")
    .args(["-sx", "-B1", "--"])
    .arg(path)
    .output()?;
  ensure!(
    du.status.success(),
    "{}",
    String::from_utf8_lossy(&du.stderr)
  );
  let allocated_bytes = String::from_utf8_lossy(&du.stdout)
    .split_whitespace()
    .next()
    .context("missing size")?
    .parse()?;
  // du counts reflinks repeatedly. A Btrfs extent can still be compressed or
  // shared with another candidate, so neither value predicts actual free space.
  let exclusive_bytes = Command::new("btrfs")
    .args(["filesystem", "du", "--raw", "-s", "--"])
    .arg(path)
    .output()
    .ok()
    .filter(|o| o.status.success())
    .and_then(|o| {
      String::from_utf8_lossy(&o.stdout)
        .lines()
        .nth(1)?
        .split_whitespace()
        .nth(1)?
        .parse()
        .ok()
    });
  Ok(Usage {
    path: path.to_owned(),
    allocated_bytes,
    exclusive_bytes,
  })
}

fn main() -> Result<()> {
  let Action::Storage { json, mut paths } = Action::parse();
  if paths.is_empty() {
    let home = PathBuf::from(env::var_os("HOME").context("missing HOME")?);
    paths = [
      ".cache",
      ".nuget/packages",
      ".npm",
      ".t3/scratch",
      ".local/share/t3/research",
      ".local/share/t3-investigations",
      ".local/share/t3-validation",
    ]
    .map(|name| home.join(name))
    .into_iter()
    .filter(|p| p.is_dir())
    .collect();
  }
  let mut rows = Vec::new();
  let mut failed = false;
  for path in paths {
    match measure(&path) {
      Ok(row) => rows.push(row),
      Err(err) => {
        failed = true;
        eprintln!("{}: {err}", path.display());
      }
    }
  }
  rows.sort_by_key(|r| std::cmp::Reverse(r.allocated_bytes));
  if json {
    println!("{}", serde_json::to_string(&rows)?);
  } else {
    println!("Allocated GiB  Exclusive GiB  Directory");
    for row in rows {
      let gib = |bytes: u64| format!("{:.2}", bytes as f64 / 1073741824.);
      println!(
        "{:>13}  {:>13}  {}",
        gib(row.allocated_bytes),
        row.exclusive_bytes.map(gib).unwrap_or_else(|| "-".into()),
        row.path.display()
      );
    }
  }
  ensure!(!failed, "Incomplete storage inventory");
  Ok(())
}
