use super::*;
use adapters::{State, Status};
use signal_hook::{
  consts::{SIGINT, SIGTERM},
  iterator::Signals,
};
use std::os::unix::process::ExitStatusExt;

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Options {
  job_record: Option<PathBuf>,
  job_unit: Option<String>,
  job_command: Option<Vec<String>>,
  result_command: Option<Vec<String>>,
}

fn identity(c: &Config) -> Result<(Value, &Path, Command, Command)> {
  let j = &c.job;
  let path = j.job_record.as_deref().context("Missing jobRecord")?;
  ensure!(path.is_absolute(), "Absolute jobRecord required");
  let job = j.job_command.as_ref().context("Missing jobCommand")?;
  let verifier = j.result_command.as_ref().context("Missing resultCommand")?;
  let id = json!({"jobId":c.owner.job_id,"watchId":c.owner.watch_id,"commandsSha256":digest(&json!([job,verifier]))});
  Ok((id, path, argv(job)?, argv(verifier)?))
}

pub fn run(c: &Config) -> Result<i32> {
  let (identity, path, mut cmd, mut verifier) = identity(c)?;
  private(path.parent().context("Missing parent")?)?;
  let lock = File::options()
    .create(true)
    .append(true)
    .open(format!("{}.lock", path.display()))?;
  lock.try_lock()?;
  ensure!(!path.try_exists()?, "Already run");
  let mut record = json!({"identity":identity,"phase":"running","startedAtUtc":now(),"invocationId":std::env::var("INVOCATION_ID").ok()});
  atomic(path, &record)?;
  let mut signals = Signals::new([SIGINT, SIGTERM])?;
  let handle = signals.handle();
  let code = if let Ok(mut child) = cmd.spawn() {
    let pid = Pid::from_raw(child.id() as i32).context("Missing job PID")?;
    let forward = std::thread::spawn(move || {
      for sig in signals.forever() {
        let _ = process::kill_process(
          pid,
          if sig == SIGINT {
            Signal::INT
          } else {
            Signal::TERM
          },
        );
      }
    });
    let outcome = child.wait();
    handle.close();
    let _ = forward.join();
    let status = outcome?;
    status
      .code()
      .unwrap_or_else(|| -status.signal().unwrap_or(1))
  } else {
    127
  };
  let valid = code == 0
    && capture(&mut verifier, Duration::from_secs(45), 65536)
      .ok()
      .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
      .is_some_and(|v| v["completionValid"] == true);
  record["phase"] = json!("finished");
  record["exitCode"] = json!(code);
  record["completionValid"] = json!(valid);
  record["finishedAtUtc"] = json!(now());
  atomic(path, &record)?;
  Ok(if code < 0 { 128 - code } else { code })
}

pub fn status(c: &Config) -> Result<Status> {
  let (id, path, _, _) = identity(c)?;
  let record = read(path)?;
  ensure!(record["identity"] == id, "Wrong job record");
  if record["phase"] == "finished" {
    let code: i32 = serde_json::from_value(record["exitCode"].clone())?;
    let valid = record["completionValid"]
      .as_bool()
      .context("Missing validation")?;
    ensure!(
      record["finishedAtUtc"]
        .as_str()
        .is_some_and(|v| !v.is_empty()),
      "Missing completion"
    );
    return Ok(Status {
      job_id: c.owner.job_id.clone(),
      state: if code == 0 && valid {
        State::Succeeded
      } else {
        State::Failed
      },
      exit_code: Some(code),
      completion_valid: valid,
    });
  }
  ensure!(record["phase"] == "running", "Missing record");
  let unit = c.job.job_unit.as_deref().context("Missing jobUnit")?;
  let id = record["invocationId"]
    .as_str()
    .context("Missing invocation")?;
  let state = adapters::systemd(c, unit, id, true)?;
  ensure!(state == State::Running, "Missing final evidence");
  Ok(Status::new(c, state))
}
