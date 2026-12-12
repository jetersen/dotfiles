use super::*;
use reqwest::blocking::Client;

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum State {
  Running,
  Succeeded,
  Failed,
  Cancelled,
  TimedOut,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
  pub job_id: String,
  pub state: State,
  pub exit_code: Option<i32>,
  #[serde(default)]
  pub completion_valid: bool,
}
impl Status {
  pub fn invalid_success(&self) -> bool {
    self.state == State::Succeeded && (!self.completion_valid || self.exit_code != Some(0))
  }

  pub fn new(c: &Config, state: State) -> Self {
    let success = state == State::Succeeded;
    Self {
      job_id: c.owner.job_id.clone(),
      state,
      exit_code: success.then_some(0),
      completion_valid: success,
    }
  }
}

#[derive(Deserialize, Serialize)]
#[serde(
  tag = "kind",
  rename_all = "lowercase",
  rename_all_fields = "camelCase",
  deny_unknown_fields
)]
pub enum Check {
  Github {
    repo: String,
    run: u64,
    sha: String,
    workflow_id: u64,
    attempt: u32,
    job: Option<String>,
    step: Option<String>,
  },
  Forgejo {
    origin: String,
    repo: String,
    run: u64,
    sha: String,
    workflow: String,
  },
  Systemd {
    unit: String,
    invocation_id: String,
    #[serde(default)]
    system: bool,
  },
  Nixos {
    host: String,
    revision: String,
    repository: Option<PathBuf>,
  },
  Record,
}

pub fn observe(c: &Config) -> Result<Status> {
  let deadline = Instant::now() + c.adapter_budget();
  let external = |args: &[String]| -> Result<Status> {
    let bytes = capture(
      &mut argv(args)?,
      deadline.saturating_duration_since(Instant::now()),
      65536,
    )
    .context("adapter command")?;
    let status: Status = serde_json::from_slice(&bytes).context("adapter JSON")?;
    ensure!(status.job_id == c.owner.job_id, "Wrong job");
    Ok(status)
  };
  if let Some(args) = &c.adapter_command {
    let status = external(args)?;
    if status.state != State::Succeeded || status.invalid_success() {
      return Ok(status);
    }
  }
  let mut running = false;
  for check in &c.checks {
    ensure!(Instant::now() < deadline, "Observation timed out");
    let status = check.lookup(c, deadline)?;
    match status.state {
      State::Succeeded => {}
      State::Running => running = true,
      _ => return Ok(status),
    }
  }
  if running {
    return Ok(Status::new(c, State::Running));
  }
  if let Some(args) = &c.then_command {
    return external(args);
  }
  Ok(Status::new(c, State::Succeeded))
}

fn sha_ok(s: &str) -> bool {
  s.len() == 40 && s.bytes().all(|b| b.is_ascii_hexdigit())
}
fn repo_ok(s: &str) -> bool {
  s.split('/').count() == 2
    && s.split('/').all(|part| {
      !matches!(part, "" | "." | "..")
        && part
          .bytes()
          .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
    })
}

fn conclusion(value: &Value) -> Result<State> {
  Ok(match value.as_str() {
    Some("success") => State::Succeeded,
    Some("cancelled" | "canceled") => State::Cancelled,
    Some("timed_out") => State::TimedOut,
    Some("failure" | "skipped" | "neutral" | "stale" | "action_required" | "startup_failure") => {
      State::Failed
    }
    _ => bail!("Unknown conclusion"),
  })
}

fn github_status(run: &Value) -> Result<State> {
  match run["status"].as_str() {
    Some("completed") => conclusion(&run["conclusion"]),
    Some("queued" | "in_progress" | "requested" | "waiting" | "pending") => Ok(State::Running),
    _ => bail!("Invalid run status"),
  }
}

fn named<'a>(rows: &'a Value, name: &str) -> Result<&'a Value> {
  let mut matches = rows
    .as_array()
    .context("Missing list")?
    .iter()
    .filter(|row| row["name"] == name);
  let row = matches.next().context("Missing job or step")?;
  ensure!(matches.next().is_none(), "Ambiguous job or step");
  Ok(row)
}

impl Check {
  fn lookup(&self, c: &Config, deadline: Instant) -> Result<Status> {
    let left = || deadline.saturating_duration_since(Instant::now());
    let state = match self {
      Self::Record => return job::status(c),
      Self::Systemd {
        unit,
        invocation_id,
        system,
      } => systemd(c, unit, invocation_id, !system)?,
      Self::Github {
        repo,
        run,
        sha,
        workflow_id,
        attempt,
        job,
        step,
      } => {
        ensure!(
          repo_ok(repo) && sha_ok(sha) && *attempt > 0 && (job.is_some() || step.is_none()),
          "Invalid GitHub target"
        );
        let api = |url: &str| -> Result<Value> {
          let bytes = capture(
            Command::new("gh").args(["api", "--hostname", "github.com", url]),
            left(),
            4194304,
          )?;
          Ok(serde_json::from_slice(&bytes)?)
        };
        let path = format!("repos/{repo}/actions/runs/{run}/attempts/{attempt}");
        let data = api(&path)?;
        ensure!(
          data["id"] == *run
            && data["head_sha"] == *sha
            && data["workflow_id"] == *workflow_id
            && data["run_attempt"] == *attempt
            && data["repository"]["full_name"] == *repo,
          "Wrong GitHub run"
        );
        let mut state = github_status(&data)?;
        if let Some(name) = job
          && state == State::Succeeded
        {
          let jobs = api(&format!("{path}/jobs?per_page=100"))?;
          ensure!(
            jobs["total_count"]
              .as_u64()
              .is_some_and(|n| Some(n as usize) == jobs["jobs"].as_array().map(Vec::len)),
            "Incomplete job list"
          );
          let selected = named(&jobs["jobs"], name)?;
          ensure!(
            selected["run_id"] == *run
              && selected["run_attempt"] == *attempt
              && selected["head_sha"] == *sha,
            "Wrong job attempt"
          );
          state = github_status(selected)?;
          if let Some(step) = step
            && state == State::Succeeded
          {
            state = github_status(named(&selected["steps"], step)?)?;
          }
        }
        state
      }
      Self::Forgejo {
        repo,
        run,
        sha,
        workflow,
        origin,
      } => {
        endpoint::https(origin)?;
        ensure!(repo_ok(repo) && sha_ok(sha), "Invalid Forgejo target");
        let client = Client::builder()
          .https_only(true)
          .redirect(reqwest::redirect::Policy::none())
          .timeout(left())
          .build()?;
        let data: Value = client
          .get(format!("{origin}/api/v1/repos/{repo}/actions/runs/{run}"))
          .send()?
          .error_for_status()?
          .json()?;
        ensure!(
          data["id"] == *run
            && data["commit_sha"] == *sha
            && data["workflow_id"] == *workflow
            && data["repository"]["full_name"] == *repo,
          "Wrong Forgejo run"
        );
        match data["status"].as_str() {
          Some("running" | "waiting" | "blocked" | "pending" | "queued") => State::Running,
          _ => {
            let stopped = chrono::DateTime::parse_from_rfc3339(
              data["stopped"].as_str().context("Missing stopped time")?,
            )?;
            ensure!(stopped.timestamp() > 0, "Run not stopped");
            conclusion(&data["status"])?
          }
        }
      }
      Self::Nixos {
        host,
        revision,
        repository,
      } => {
        ensure!(
          sha_ok(revision)
            && !host.is_empty()
            && !host.starts_with('-')
            && host
              .bytes()
              .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b)),
          "Invalid NixOS target"
        );
        let ssh = |cmd: &str| {
          capture(
            Command::new("ssh").args(["-oBatchMode=yes", "-oConnectTimeout=5", host, cmd]),
            left(),
            65536,
          )
        };
        let version: Value = serde_json::from_slice(&ssh("nixos-version --json")?)?;
        let active = version["configurationRevision"]
          .as_str()
          .filter(|s| sha_ok(s))
          .context("Missing active revision")?;
        let raw = ssh(
          "systemctl show nixos-upgrade.service -p LoadState -p ActiveState -p Result -p ExecMainStatus -p ExecMainExitTimestampMonotonic",
        )?;
        let fields = fields(&raw)?;
        let mut selected = active == revision;
        if !selected && let Some(repo) = repository {
          ensure!(repo.is_absolute(), "Absolute repository required");
          let status = Command::new("git")
            .arg("-C")
            .arg(repo)
            .args(["merge-base", "--is-ancestor", revision, active])
            .stderr(Stdio::null())
            .status()?;
          ensure!(
            matches!(status.code(), Some(0 | 1)),
            "Unable to verify ancestry"
          );
          selected = status.success();
        }
        if selected {
          unit_state(&fields)?
        } else {
          State::Running
        }
      }
    };
    Ok(Status::new(c, state))
  }
}

pub fn systemd(c: &Config, unit: &str, id: &str, user: bool) -> Result<State> {
  ensure!(
    id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit()) && endpoint::service(unit),
    "Invalid systemd target"
  );
  let mut ctl = Command::new(&c.systemctl);
  if user {
    ctl.arg("--user");
  }
  let raw=capture(ctl.args(["show",unit,"--property=LoadState,ActiveState,SubState,InvocationID,ExecMainStatus,ExecMainExitTimestampMonotonic,Result"]),Duration::from_secs(5),16384)?;
  let fields = fields(&raw)?;
  ensure!(
    fields.get("InvocationID") == Some(&id),
    "Invocation changed"
  );
  unit_state(&fields)
}

fn unit_state(fields: &std::collections::BTreeMap<&str, &str>) -> Result<State> {
  ensure!(
    fields.get("LoadState") == Some(&"loaded"),
    "Unit unavailable"
  );
  match fields.get("ActiveState").copied() {
    Some("active") if fields.get("SubState") == Some(&"exited") => {}
    Some("activating" | "active" | "deactivating" | "reloading") => return Ok(State::Running),
    Some("failed") => return Ok(State::Failed),
    Some("inactive") => {}
    _ => bail!("Unknown service state"),
  }
  ensure!(
    fields
      .get("ExecMainExitTimestampMonotonic")
      .and_then(|v| v.parse::<u64>().ok())
      .is_some_and(|v| v > 0),
    "Missing exit evidence"
  );
  Ok(
    if fields.get("Result") == Some(&"success") && fields.get("ExecMainStatus") == Some(&"0") {
      State::Succeeded
    } else {
      State::Failed
    },
  )
}
