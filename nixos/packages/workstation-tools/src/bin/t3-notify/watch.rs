use super::*;
use adapters::{State, Status};

fn unit(c: &Config) -> String {
  format!("t3-notify-{}", c.owner.watch_id)
}
fn description(c: &Config) -> String {
  format!("T3 completion notifier {}", c.owner.watch_id)
}

struct PollLock(File);

impl Drop for PollLock {
  fn drop(&mut self) {
    // A concurrent fork can briefly retain the descriptor until exec.
    // Release our lock even when that descriptor is still open.
    let _ = self.0.unlock();
  }
}

#[test]
fn unlocks_even_if_a_child_holds_a_duplicate() -> Result<()> {
  let dir = tempfile::tempdir()?;
  let path = dir.path().join("poll.lock");
  let file = File::create(&path)?;
  file.try_lock()?;
  let _inherited = file.try_clone()?;
  let guard = PollLock(file);
  let next = File::open(path)?;
  assert!(matches!(next.try_lock(), Err(fs::TryLockError::WouldBlock)));
  drop(guard);
  next.try_lock()?;
  Ok(())
}

fn lock(c: &Config) -> Result<Option<PollLock>> {
  let dir = &c.state_directory;
  private(dir)?;
  let file = File::options()
    .create(true)
    .append(true)
    .open(dir.join("poll.lock"))?;
  match file.try_lock() {
    Err(fs::TryLockError::WouldBlock) => return Ok(None),
    Err(e) => return Err(e.into()),
    Ok(()) => {}
  }
  let guard = PollLock(file);
  let path = dir.join("owner.json");
  let mut owner = json!(c.owner);
  owner["targetSha256"] = json!(digest(&json!([
    c.checks,
    c.adapter_command,
    c.then_command,
    c.job
  ])));
  if path.try_exists()? {
    ensure!(read(&path)? == owner, "Watch identity changed");
  } else {
    ensure!(
      !dir.join("pending-terminal.json").try_exists()?
        && !dir.join("notified.json").try_exists()?,
      "Unowned state"
    );
    atomic(&path, &owner)?;
  }
  Ok(Some(guard))
}

fn stop(c: &Config) -> Result<()> {
  let timer = format!("{}.timer", unit(c));
  let ctl = |args: &[&str]| capture(c.ctl().args(args), Duration::from_secs(5), 16384);
  let raw = ctl(&[
    "show",
    &timer,
    "--property=LoadState,Transient,Description,Unit",
  ])?;
  let fields = fields(&raw)?;
  if fields.get("LoadState") == Some(&"not-found") {
    return Ok(());
  }
  ensure!(
    fields.get("Transient") == Some(&"yes")
      && fields.get("Description") == Some(&description(c).as_str())
      && fields.get("Unit") == Some(&format!("{}.service", unit(c)).as_str()),
    "Timer ownership mismatch"
  );
  ctl(&["stop", &timer])?;
  ensure!(
    matches!(
      ctl(&["show", &timer, "--property=ActiveState", "--value"])?.trim_ascii(),
      b"inactive" | b"failed" | b""
    ),
    "Timer still active"
  );
  Ok(())
}

fn event(c: &Config) -> Result<Option<Value>> {
  let failures = c.state_directory.join("observation-failures.json");
  let mut event = json!(c.owner);
  event["observedAtUtc"] = json!(now());
  match adapters::observe(c) {
    Ok(status) => {
      let invalid = status.invalid_success();
      let Status {
        job_id,
        mut state,
        exit_code,
        completion_valid,
      } = status;
      if invalid {
        state = State::Failed;
      }
      if failures.try_exists()? {
        fs::remove_file(failures)?;
      }
      atomic(
        &c.state_directory.join("last-check.json"),
        &json!({"atUtc":now(),"jobId":job_id,"state":state}),
      )?;
      if state == State::Running {
        return Ok(None);
      }
      event["event"] = json!("job_terminal");
      event["status"] = json!(state);
      event["reason"] = json!(if invalid {
        "invalid_completion"
      } else {
        "terminal"
      });
      event["exitCode"] = json!(exit_code);
      event["completionValid"] = json!(completion_valid);
    }
    Err(error) => {
      let previous = if failures.try_exists()? {
        read(&failures)?["consecutiveFailures"]
          .as_u64()
          .context("Malformed counter")?
      } else {
        0
      };
      let count = previous + 1;
      atomic(
        &failures,
        &json!({"atUtc":now(),"consecutiveFailures":count}),
      )?;
      println!(
        "{}",
        json!({"event":"observation_failed","atUtc":now(),"consecutiveFailures":count})
      );
      if count < u64::from(c.observation_failure_limit.unwrap_or(3)) {
        return Err(error);
      }
      event["event"] = json!("observation_failed");
      event["status"] = json!("unknown");
      event["reason"] = json!("observation_failed");
      event["exitCode"] = Value::Null;
      event["completionValid"] = json!(false);
      event["consecutiveFailures"] = json!(count);
    }
  }
  event["eventId"] = json!(digest(&event));
  Ok(Some(event))
}

fn validate(c: &Config, event: &Value) -> Result<()> {
  let mut copy = event.clone();
  let object = copy.as_object_mut().context("Malformed event")?;
  let id = object.remove("eventId").context("Missing ID")?;
  for (k, v) in json!(c.owner).as_object().unwrap() {
    ensure!(object.get(k) == Some(v), "Wrong event owner");
  }
  ensure!(id == digest(&copy), "Corrupt event");
  if event["event"] == "job_terminal" {
    let state: State = serde_json::from_value(event["status"].clone())?;
    ensure!(
      state != State::Running
        && (state != State::Succeeded
          || (event["exitCode"] == 0 && event["completionValid"] == true)),
      "Invalid terminal state"
    );
  } else {
    ensure!(
      event["event"] == "observation_failed"
        && event["status"] == "unknown"
        && event["exitCode"].is_null()
        && event["completionValid"] == false,
      "Invalid alert"
    );
  }
  Ok(())
}

pub fn tick(c: &Config) -> Result<()> {
  let Some(_lock) = lock(c)? else { return Ok(()) };
  let pending = c.state_directory.join("pending-terminal.json");
  let sent = c.state_directory.join("notified.json");
  let event = if pending.try_exists()? {
    let value = read(&pending)?;
    validate(c, &value)?;
    value
  } else {
    ensure!(!sent.try_exists()?, "Missing pending event");
    let Some(value) = event(c)? else {
      println!("{}", json!({"event":"job_running","atUtc":now()}));
      return Ok(());
    };
    atomic(&pending, &value)?;
    println!(
      "{}",
      json!({"event":"terminal_detected","atUtc":now(),"status":value["status"]})
    );
    value
  };
  if sent.try_exists()? {
    let receipt = read(&sent)?;
    ensure!(
      receipt["owner"] == json!(c.owner)
        && receipt["eventId"] == event["eventId"]
        && matches!(receipt["outcome"].as_str(), Some("accepted" | "duplicate")),
      "Wrong receipt"
    );
  } else {
    let observed = chrono::DateTime::parse_from_rfc3339(
      event["observedAtUtc"]
        .as_str()
        .context("Missing timestamp")?,
    )?;
    if Utc::now().signed_duration_since(observed) >= chrono::Duration::days(6) {
      println!(
        "{}",
        json!({"event":"delivery_expired_needs_reconciliation","atUtc":now()})
      );
    } else {
      let outcome = endpoint::post(c, &event).context("webhook delivery")?;
      atomic(
        &sent,
        &json!({"atUtc":now(),"owner":c.owner,"eventId":event["eventId"],"outcome":outcome,"dispatchVerified":false}),
      )?;
      println!(
        "{}",
        json!({"event":"webhook_accepted","atUtc":now(),"status":event["status"],"outcome":outcome})
      );
    }
  }
  stop(c).context("timer cleanup")
}

pub fn start(c: &Config, path: &Path, interval: &str) -> Result<()> {
  ensure!(
    ["s", "min", "h"].iter().any(|suffix| interval
      .strip_suffix(suffix)
      .is_some_and(|n| !n.starts_with('0')
        && !n.is_empty()
        && n.bytes().all(|b| b.is_ascii_digit()))),
    "Invalid interval"
  );
  endpoint::resolve(c).context("credential preflight")?;
  let _lock = lock(c)?.context("Busy")?;
  ensure!(
    !c.state_directory.join("notified.json").try_exists()?,
    "Already notified"
  );
  // Keep the profile symlink so systemd can find the executable after a GC.
  let exe = std::env::args_os()
    .next()
    .map(PathBuf::from)
    .filter(|p| p.is_absolute())
    .or_else(|| {
      let current = std::env::current_exe().ok()?;
      std::env::split_paths(&std::env::var_os("PATH")?)
        .map(|dir| dir.join("t3-notify"))
        .find(|path| path.is_absolute() && path.canonicalize().ok().as_ref() == Some(&current))
    })
    .context("Start using the absolute profile path")?;
  let log = c.state_directory.join("watcher.log");
  capture(
    Command::new("systemd-run")
      .args([
        "--user",
        &format!("--unit={}", unit(c)),
        &format!("--description={}", description(c)),
        "--on-active=5s",
        &format!("--on-unit-inactive={interval}"),
        "--timer-property=AccuracySec=1s",
        "--property=Type=exec",
        "--property=RuntimeMaxSec=120",
        "--property=TimeoutStopSec=5",
        "--property=KillMode=control-group",
        "--property=UMask=0077",
        "--property=LimitCORE=0",
        "--property=StandardError=null",
        &format!("--property=StandardOutput=append:{}", log.display()),
      ])
      .arg(exe)
      .args(["tick", "--config"])
      .arg(path.canonicalize()?),
    Duration::from_secs(10),
    16384,
  )?;
  println!(
    "{}",
    json!({"event":"timer_started","timerUnit":format!("{}.timer",unit(c)),"interval":interval,"log":log})
  );
  Ok(())
}
