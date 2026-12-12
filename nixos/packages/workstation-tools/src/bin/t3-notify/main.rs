mod adapters;
mod endpoint;
mod job;
mod watch;

use anyhow::{Context, Result, bail, ensure};
use chrono::Utc;
use clap::{Parser, ValueEnum};
use rustix::{
  fs::{Mode, OFlags, fcntl_getfl, fcntl_setfl},
  process::{self, Pid, Signal},
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
  fs::{self, File},
  io::{ErrorKind, Read, Write},
  os::unix::{
    fs::{DirBuilderExt, MetadataExt},
    process::CommandExt,
  },
  path::{Path, PathBuf},
  process::{Command, Stdio},
  time::{Duration, Instant},
};

#[derive(Parser)]
struct Cli {
  #[arg(value_enum)]
  action: Action,
  #[arg(long)]
  config: PathBuf,
  #[arg(long, default_value = "5min")]
  interval: String,
}

#[derive(ValueEnum, Clone, Copy)]
enum Action {
  Start,
  Tick,
  Check,
  Preflight,
  Run,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Owner {
  watch_id: String,
  job_id: String,
  scheduled_task_id: String,
  thread_id: String,
  project_id: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Config {
  #[serde(flatten)]
  owner: Owner,
  state_directory: PathBuf,
  systemctl: PathBuf,
  #[serde(default)]
  checks: Vec<adapters::Check>,
  adapter_command: Option<Vec<String>>,
  then_command: Option<Vec<String>>,
  endpoint_command: Option<Vec<String>>,
  https_origin: Option<String>,
  t3_compatibility: Option<endpoint::Runtime>,
  #[serde(flatten)]
  job: job::Options,
  adapter_timeout: Option<f64>,
  endpoint_timeout: Option<f64>,
  http_timeout: Option<f64>,
  observation_failure_limit: Option<u32>,
}

fn argv(args: &[String]) -> Result<Command> {
  ensure!(
    !args.is_empty() && Path::new(&args[0]).is_absolute() && args.iter().all(|arg| !arg.is_empty()),
    "Absolute command required"
  );
  let mut cmd = Command::new(&args[0]);
  cmd.args(&args[1..]);
  Ok(cmd)
}

impl Config {
  fn load(path: &Path) -> Result<Self> {
    let raw = read(path)?;
    ensure!(raw.get("tailnetHttp").is_none(), "Remote HTTP unsupported");
    let c: Self = serde_json::from_value(raw)?;
    for v in [
      &c.owner.job_id,
      &c.owner.scheduled_task_id,
      &c.owner.project_id,
      &c.owner.thread_id,
    ] {
      ensure!((1..=256).contains(&v.chars().count()), "Invalid identity");
    }
    ensure!(
      uuid::Uuid::parse_str(&c.owner.watch_id)?.to_string() == c.owner.watch_id,
      "Invalid watch ID"
    );
    ensure!(
      c.systemctl.is_absolute() && c.state_directory.is_absolute(),
      "Absolute paths required"
    );
    for args in [&c.adapter_command, &c.then_command, &c.endpoint_command]
      .into_iter()
      .flatten()
    {
      argv(args)?;
    }
    ensure!(
      c.checks.is_empty() == c.adapter_command.is_some(),
      "Choose checks or adapterCommand"
    );
    ensure!(
      c.endpoint_command.is_some() != c.t3_compatibility.is_some(),
      "Choose one credential source"
    );
    ensure!(
      (1..=100).contains(&c.observation_failure_limit.unwrap_or(3)),
      "Invalid retry limit"
    );
    for (value, max) in [
      (c.adapter_timeout, 60.),
      (c.endpoint_timeout, 10.),
      (c.http_timeout, 15.),
    ] {
      if let Some(t) = value {
        ensure!(t > 0. && t <= max, "Invalid timeout");
      }
    }
    if let Some(origin) = &c.https_origin {
      endpoint::https(origin)?;
    }
    Ok(c)
  }
  fn ctl(&self) -> Command {
    let mut cmd = Command::new(&self.systemctl);
    cmd.arg("--user");
    cmd
  }
  fn adapter_budget(&self) -> Duration {
    Duration::from_secs_f64(self.adapter_timeout.unwrap_or(45.))
  }
}

fn read(path: &Path) -> Result<Value> {
  Ok(serde_json::from_reader(File::open(path)?)?)
}
fn now() -> String {
  Utc::now().to_rfc3339()
}
fn digest(value: &Value) -> String {
  format!("{:x}", Sha256::digest(value.to_string()))
}

fn atomic(path: &Path, value: &Value) -> Result<()> {
  let dir = path.parent().context("Missing parent")?;
  let mut temp = tempfile::NamedTempFile::new_in(dir)?;
  writeln!(temp, "{value}")?;
  temp.as_file().sync_all()?;
  temp.persist(path)?;
  File::open(dir)?.sync_all()?;
  Ok(())
}

fn private(dir: &Path) -> Result<()> {
  ensure!(dir.is_absolute(), "Expected absolute directory");
  fs::DirBuilder::new()
    .recursive(true)
    .mode(0o700)
    .create(dir)?;
  let meta = dir.symlink_metadata()?;
  ensure!(
    meta.is_dir() && meta.uid() == process::getuid().as_raw() && meta.mode() & 0o077 == 0,
    "Private state directory required"
  );
  Ok(())
}

// Keep the leader unreaped until stdout closes. Descendants can hold the pipe
// open even after the leader exits, so always clean up the whole process group.
fn capture(cmd: &mut Command, timeout: Duration, limit: usize) -> Result<Vec<u8>> {
  let deadline = Instant::now() + timeout;
  let mut child = cmd
    .process_group(0)
    .stdout(Stdio::piped())
    .stderr(Stdio::null())
    .stdin(Stdio::null())
    .spawn()?;
  let pid = Pid::from_raw(child.id() as i32).context("Missing child PID")?;
  let result = (|| {
    let mut pipe = child.stdout.take().context("No pipe")?;
    fcntl_setfl(&pipe, fcntl_getfl(&pipe)? | OFlags::NONBLOCK)?;
    let mut data = Vec::new();
    let mut buf = [0; 8192];
    loop {
      ensure!(Instant::now() < deadline, "Timed out");
      match pipe.read(&mut buf) {
        Ok(0) => {
          if let Some(status) = child.try_wait()? {
            ensure!(status.success(), "Command failed");
            return Ok(data);
          }
        }
        Ok(n) => {
          ensure!(data.len() + n <= limit, "Output limit");
          data.extend_from_slice(&buf[..n]);
          continue;
        }
        Err(e) if e.kind() == ErrorKind::WouldBlock => {}
        Err(e) => return Err(e.into()),
      }
      std::thread::sleep(Duration::from_millis(10));
    }
  })();
  let _ = process::kill_process_group(pid, Signal::KILL);
  child.wait()?;
  result
}

fn fields(bytes: &[u8]) -> Result<std::collections::BTreeMap<&str, &str>> {
  Ok(
    std::str::from_utf8(bytes)?
      .lines()
      .filter_map(|line| line.split_once('='))
      .collect(),
  )
}

fn execute(cli: &Cli) -> Result<i32> {
  process::setrlimit(
    process::Resource::Core,
    process::Rlimit {
      current: Some(0),
      maximum: Some(0),
    },
  )?;
  process::umask(Mode::from_raw_mode(0o077));
  let c = Config::load(&cli.config)?;
  match cli.action {
    Action::Start => watch::start(&c, &cli.config, &cli.interval)?,
    Action::Tick => watch::tick(&c)?,
    Action::Preflight => {
      endpoint::resolve(&c)?;
      println!("credential_preflight_ok");
    }
    Action::Check => {
      let mut status = adapters::observe(&c)?;
      if status.invalid_success() {
        status.state = adapters::State::Failed;
      }
      println!("{}", serde_json::to_value(status)?)
    }
    Action::Run => return job::run(&c),
  }
  Ok(0)
}

fn main() {
  let cli = Cli::parse();
  match execute(&cli) {
    Ok(code) => std::process::exit(code),
    Err(e) => {
      // Only a static stage is safe to log. Errors may contain bearer URLs or adapter output.
      let stage = e
        .downcast_ref::<&'static str>()
        .copied()
        .unwrap_or("watch operation");
      println!(
        "{}",
        json!({"event":"poll_failed","stage":stage,"atUtc":now()})
      );
      std::process::exit(1)
    }
  }
}

#[cfg(test)]
mod tests;
