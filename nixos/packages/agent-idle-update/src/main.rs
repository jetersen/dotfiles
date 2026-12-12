mod codex;
mod t3code;

use anyhow::{Context, Result, bail, ensure};
use std::{
  env, fs,
  process::{Command, ExitCode},
};

enum Server {
  Codex,
  T3Code,
}

impl Server {
  fn unit(&self) -> &'static str {
    match self {
      Self::Codex => "codex.service",
      Self::T3Code => "t3code.service",
    }
  }

  fn idle(&self, pid: i32) -> Result<bool> {
    match self {
      Self::Codex => codex::check(pid),
      Self::T3Code => {
        let home = env::home_dir().context("missing home directory")?;
        t3code::check(&home.join(".t3/userdata/statev2.sqlite"))
          .context("reading T3 Code run status")
      }
    }
  }
}

fn candidate(state: &str, marker: &str) -> Result<Option<i32>> {
  let property = |name: &str| {
    state
      .lines()
      .find_map(|line| line.strip_prefix(name))
      .with_context(|| format!("systemctl omitted {name}"))
  };
  if property("SubState=")? != "running"
    || !property("Job=")?.is_empty()
    || property("NeedDaemonReload=")? != "no"
    || !property("Environment=")?
      .split_whitespace()
      .any(|entry| entry == marker)
  {
    return Ok(None);
  }
  // The marker hashes the whole Nix unit, including ExecStart. An external
  // drop-in could override the command without changing that marker.
  ensure!(
    property("DropInPaths=")?.is_empty(),
    "unexpected systemd unit overrides"
  );
  let pid: i32 = property("MainPID=")?
    .parse()
    .context("invalid systemd MainPID")?;
  ensure!(pid > 0, "running service has no main process");
  Ok(Some(pid))
}

fn apply(server: Server, marker: &str) -> Result<()> {
  let current = || -> Result<Option<i32>> {
    let output = Command::new("systemctl")
      .args([
        "--user",
        "show",
        "--all",
        server.unit(),
        "--property=MainPID,SubState,Job,NeedDaemonReload,Environment,DropInPaths",
      ])
      .output()
      .context("running systemctl show")?;
    ensure!(
      output.status.success(),
      "systemctl show failed: {}",
      String::from_utf8_lossy(&output.stderr).trim()
    );
    candidate(std::str::from_utf8(&output.stdout)?, marker)
  };
  let Some(pid) = current()? else { return Ok(()) };
  // systemd shows the loaded unit. The process still has its original revision.
  let env = fs::read(format!("/proc/{pid}/environ"))
    .with_context(|| format!("reading revision of PID {pid}"))?;
  if env
    .split(|b| *b == 0)
    .any(|entry| entry == marker.as_bytes())
  {
    return Ok(());
  }
  if server.idle(pid)? && current()? == Some(pid) {
    let status = Command::new("systemctl")
      .args(["--user", "try-restart", server.unit()])
      .status()?;
    ensure!(
      status.success(),
      "restarting {} failed: {status}",
      server.unit()
    );
  }
  Ok(())
}

fn run() -> Result<ExitCode> {
  let args: Vec<_> = env::args().skip(1).collect();
  let server = match args.first().map(String::as_str) {
    Some("codex") => Server::Codex,
    Some("t3code") => Server::T3Code,
    _ => bail!("expected codex or t3code"),
  };
  match args.as_slice() {
    [_, flag, pid] if flag == "--check" => {
      let idle = server.idle(pid.parse().context("invalid PID")?)?;
      Ok(if idle {
        ExitCode::SUCCESS
      } else {
        ExitCode::FAILURE
      })
    }
    [_, marker] if marker.contains("_NIX_UNIT_REVISION=") => {
      apply(server, marker)?;
      Ok(ExitCode::SUCCESS)
    }
    _ => bail!("expected a unit revision or --check <pid>"),
  }
}

fn main() -> ExitCode {
  run().unwrap_or_else(|error| {
    eprintln!("Cannot apply idle update: {error:#}");
    ExitCode::from(2)
  })
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn require_the_expected_loaded_unit_without_pending_jobs() {
    let state = "SubState=running\nJob=\nNeedDaemonReload=no\nMainPID=42\nEnvironment=A=1 REV=2\nDropInPaths=";
    let check = |s: &str| candidate(s, "REV=2");
    assert_eq!(check(state).unwrap(), Some(42));
    for (before, after) in [
      ("Job=", "Job=12"),
      ("Reload=no", "Reload=yes"),
      ("REV=2", "REV=22"),
      ("running", "stopped"),
    ] {
      assert_eq!(check(&state.replace(before, after)).unwrap(), None);
    }
    assert!(check(&state.replace("42", "0")).is_err());
    assert!(check(&state.replace("MainPID=", "Other=")).is_err());
    assert!(check(&format!("{state}/override.conf")).is_err());
  }
}
