mod codex;
mod t3code;

use std::{
  env, fs,
  process::{Command, ExitCode},
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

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
        let home = env::home_dir().ok_or("missing home directory")?;
        Ok(t3code::check(&home.join(".t3/userdata/statev2.sqlite"))?)
      }
    }
  }
}

fn candidate(state: &str, marker: &str, start: &str) -> Option<i32> {
  let property = |name| state.lines().find_map(|line| line.strip_prefix(name));
  let exe = start.split_whitespace().next()?;
  let expected = format!("{{ path={exe} ; argv[]={start} ; ignore_errors=no ; ");
  if property("SubState=")? != "running"
    || !property("Job=")?.is_empty()
    || property("NeedDaemonReload=")? != "no"
    || !property("ExecStart=")?.starts_with(&expected)
    || !property("Environment=")?
      .split_whitespace()
      .any(|entry| entry == marker)
  {
    return None;
  }
  property("MainPID=")?.parse().ok().filter(|pid| *pid > 0)
}

fn apply(server: Server, marker: &str, start: &str) -> Result<()> {
  let current = || -> Result<Option<i32>> {
    let output = Command::new("systemctl")
      .args([
        "--user",
        "show",
        "--all",
        server.unit(),
        "--property=MainPID,SubState,Job,NeedDaemonReload,Environment,ExecStart",
      ])
      .output()?;
    if !output.status.success() {
      return Err("systemctl show failed".into());
    }
    Ok(candidate(
      std::str::from_utf8(&output.stdout)?,
      marker,
      start,
    ))
  };
  let Some(pid) = current()? else { return Ok(()) };
  // systemd shows the loaded unit. The process still has its original revision.
  let env = fs::read(format!("/proc/{pid}/environ"))?;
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
    if !status.success() {
      return Err("systemctl try-restart failed".into());
    }
  }
  Ok(())
}

fn run() -> Result<ExitCode> {
  let args: Vec<_> = env::args().skip(1).collect();
  let server = match args.first().map(String::as_str) {
    Some("codex") => Server::Codex,
    Some("t3code") => Server::T3Code,
    _ => return Err("expected codex or t3code".into()),
  };
  match args.as_slice() {
    [_, flag, pid] if flag == "--check" => {
      Ok(ExitCode::from(u8::from(!server.idle(pid.parse()?)?)))
    }
    [_, marker, start] => {
      apply(server, marker, start)?;
      Ok(ExitCode::SUCCESS)
    }
    _ => Err("expected <revision> <command> or --check <pid>".into()),
  }
}

fn main() -> ExitCode {
  run().unwrap_or_else(|error| {
    eprintln!("Cannot apply idle update: {error}");
    ExitCode::from(2)
  })
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn require_the_expected_loaded_unit_without_pending_jobs() {
    let state = "SubState=running\nJob=\nNeedDaemonReload=no\nMainPID=42\nEnvironment=A=1 REV=2\nExecStart={ path=/bin/app ; argv[]=/bin/app serve ; ignore_errors=no ; ... }";
    let check = |s: &str| candidate(s, "REV=2", "/bin/app serve");
    assert_eq!(check(state), Some(42));
    for (before, after) in [
      ("Job=", "Job=12"),
      ("Reload=no", "Reload=yes"),
      ("REV=2", "REV=22"),
      ("serve", "stop"),
      ("running", "stopped"),
      ("42", "0"),
    ] {
      assert_eq!(check(&state.replace(before, after)), None);
    }
  }
}
