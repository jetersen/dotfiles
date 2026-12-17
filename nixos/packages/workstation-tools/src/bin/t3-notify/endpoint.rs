use super::*;
use hmac::{Hmac, KeyInit, Mac};
use reqwest::{Url, blocking::Client};
use rusqlite::{Connection, OpenFlags};
use std::collections::BTreeSet;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Runtime {
  origin: String,
  database: PathBuf,
  runtime_unit: Option<String>,
  runtime_pid: Option<u32>,
  runtime_identity: Option<Value>,
}

pub struct Endpoint {
  url: Url,
  key: Option<String>,
}

pub fn service(name: &str) -> bool {
  name.ends_with(".service")
    && name.len() <= 255
    && !name.starts_with(['-', '.'])
    && name
      .bytes()
      .all(|b| b.is_ascii_alphanumeric() || b"_:@.-".contains(&b))
}

pub fn https(origin: &str) -> Result<()> {
  let parsed = Url::parse(origin)?;
  ensure!(
    parsed.scheme() == "https"
      && parsed.origin().ascii_serialization() == origin
      && parsed.host().is_some(),
    "Invalid HTTPS origin"
  );
  Ok(())
}

fn destination(url: &str, origin: Option<&str>) -> Result<Url> {
  let parsed = Url::parse(url)?;
  ensure!(
    url == parsed.as_str()
      && parsed.username().is_empty()
      && parsed.password().is_none()
      && parsed.query().is_none()
      && parsed.fragment().is_none(),
    "Unsafe endpoint"
  );
  if let Some(origin) = origin {
    https(origin)?;
    ensure!(
      parsed.origin().ascii_serialization() == origin,
      "Wrong origin"
    );
  } else {
    ensure!(
      parsed.scheme() == "http"
        && matches!(parsed.host_str(), Some("127.0.0.1" | "[::1]"))
        && parsed.port().is_some_and(|p| p != 0),
      "Expected literal loopback URL"
    );
  }
  Ok(parsed)
}

fn runtime(pid: u32) -> Result<Value> {
  ensure!(
    pid > 0 && fs::metadata(format!("/proc/{pid}"))?.uid() == process::getuid().as_raw(),
    "Wrong runtime owner"
  );
  let stat = fs::read_to_string(format!("/proc/{pid}/stat"))?;
  let ticks = stat
    .rsplit_once(')')
    .and_then(|(_, fields)| fields.split_whitespace().nth(19))
    .context("Invalid /proc")?
    .parse::<u64>()?;
  Ok(
    json!({"bootId":fs::read_to_string("/proc/sys/kernel/random/boot_id")?.trim(),"startTicks":ticks}),
  )
}

impl Runtime {
  fn identity(&self, c: &Config) -> Result<(u32, Value)> {
    if let Some(unit) = &self.runtime_unit {
      ensure!(
        service(unit) && self.runtime_pid.is_none() && self.runtime_identity.is_none(),
        "Invalid service"
      );
      let raw = capture(
        c.ctl()
          .args(["show", unit, "--property=LoadState,ActiveState,MainPID"]),
        Duration::from_secs(2),
        4096,
      )?;
      let fields = fields(&raw)?;
      ensure!(
        fields.get("LoadState") == Some(&"loaded") && fields.get("ActiveState") == Some(&"active"),
        "Service unavailable"
      );
      let pid = fields.get("MainPID").context("Missing PID")?.parse()?;
      let id = runtime(pid)?;
      self.binding(pid)?;
      Ok((pid, id))
    } else {
      let pid = self.runtime_pid.context("Missing runtime")?;
      let id = runtime(pid)?;
      ensure!(
        Some(&id) == self.runtime_identity.as_ref(),
        "Runtime changed"
      );
      Ok((pid, id))
    }
  }

  // Verify that this service owns both the database inode and the listening socket.
  fn binding(&self, pid: u32) -> Result<()> {
    let origin = destination(&format!("{}/", self.origin), None)?;
    let db = self.database.metadata()?;
    let mut owns = false;
    let mut sockets = BTreeSet::new();
    for fd in fs::read_dir(format!("/proc/{pid}/fd"))? {
      let path = fd?.path();
      if let Ok(stat) = path.metadata() {
        owns |= (stat.dev(), stat.ino()) == (db.dev(), db.ino());
      }
      if let Ok(target) = path.read_link()
        && let Some(n) = target
          .to_str()
          .and_then(|s| s.strip_prefix("socket:[")?.strip_suffix(']'))
      {
        sockets.insert(n.to_string());
      }
    }
    ensure!(owns, "Wrong runtime database");
    let (table, address) = if origin.host_str() == Some("127.0.0.1") {
      ("tcp", "0100007F")
    } else {
      ("tcp6", "00000000000000000000000001000000")
    };
    for line in fs::read_to_string(format!("/proc/{pid}/net/{table}"))?
      .lines()
      .skip(1)
    {
      let f: Vec<_> = line.split_whitespace().collect();
      if f.len() > 9
        && f[3] == "0A"
        && sockets.contains(f[9])
        && let Some((host, port)) = f[1].split_once(':')
        && (host == address || host.bytes().all(|b| b == b'0'))
        && u16::from_str_radix(port, 16).ok() == origin.port()
      {
        return Ok(());
      }
    }
    bail!("Wrong runtime listener")
  }

  fn credentials(&self, c: &Config) -> Result<Value> {
    let local = destination(&format!("{}/", self.origin), None)?;
    ensure!(
      local.path() == "/" && self.database.is_absolute(),
      "Invalid local runtime"
    );
    let before = self.identity(c)?;
    let db = Connection::open_with_flags(&self.database, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    db.busy_timeout(Duration::from_secs(2))?;
    let o = &c.owner;
    let (token,key,raw):(String,Option<String>,String)=db.query_row(
      "SELECT webhook_token,webhook_secret,schedule_json FROM scheduled_tasks WHERE task_id=?1 AND enabled=1 AND project_id=?2 AND thread_id=?3",
      [&o.scheduled_task_id,&o.project_id,&o.thread_id],|row|Ok((row.get(0)?,row.get(1)?,row.get(2)?)))?;
    let schedule: Value = serde_json::from_str(&raw)?;
    let filters = schedule["filters"].as_array().context("Missing filters")?;
    let dedupe = &schedule["dedupe"];
    ensure!(
      schedule["type"] == "webhook"
        && dedupe["replayKey"] == "{{body.eventId}}"
        && dedupe["coalesceKey"].is_null()
        && dedupe["coalesceWindowSeconds"].is_null()
        && filters.contains(&json!({"path":"body.watchId","op":"equals","value":o.watch_id}))
        && filters.contains(&json!({"path":"body.jobId","op":"equals","value":o.job_id}))
        && filters.contains(
          &json!({"path":"body.event","op":"in","value":["job_terminal","observation_failed"]})
        ),
      "Wrong schedule"
    );
    ensure!(
      !token.is_empty() && token.len() <= 512 && !matches!(token.as_str(), "." | ".."),
      "Invalid token"
    );
    ensure!(self.identity(c)? == before, "Runtime changed");
    let mut url = Url::parse(c.https_origin.as_ref().unwrap_or(&self.origin))?;
    url
      .path_segments_mut()
      .map_err(|_| anyhow::anyhow!("Invalid origin"))?
      .extend(["api", "hooks", &o.scheduled_task_id, &token]);
    let mut creds = json!({"url":url.as_str()});
    if !schedule["signature"].is_null() {
      ensure!(
        schedule["signature"]
          == json!({"header":"x-t3-notify-signature","encoding":"hex","prefix":"sha256="}),
        "Wrong signature"
      );
      creds["signingKey"] = json!(key.context("Missing signing key")?);
    }
    Ok(creds)
  }
}

pub fn resolve(c: &Config) -> Result<Endpoint> {
  let credentials = if let Some(rt) = &c.t3_compatibility {
    rt.credentials(c)?
  } else {
    let mut cmd = argv(c.endpoint_command.as_deref().context("Missing resolver")?)?;
    serde_json::from_slice(
      &capture(
        &mut cmd,
        Duration::from_secs_f64(c.endpoint_timeout.unwrap_or(5.)),
        16384,
      )
      .context("endpoint command")?,
    )?
  };
  let url = destination(
    credentials["url"].as_str().context("Missing URL")?,
    c.https_origin.as_deref(),
  )?;
  let key = credentials
    .get("signingKey")
    .map(|key| {
      key
        .as_str()
        .filter(|s| (32..=4096).contains(&s.len()))
        .map(String::from)
        .context("Invalid signing key")
    })
    .transpose()?;
  Ok(Endpoint { url, key })
}

pub fn post(c: &Config, event: &Value) -> Result<String> {
  let endpoint = resolve(c)?;
  let client = Client::builder()
    .no_proxy()
    .redirect(reqwest::redirect::Policy::none())
    .timeout(Duration::from_secs_f64(c.http_timeout.unwrap_or(10.)))
    .build()?;
  let bytes = serde_json::to_vec(event)?;
  let mut request = client
    .post(endpoint.url)
    .header("content-type", "application/json");
  if let Some(key) = endpoint.key {
    let mut mac = Hmac::<Sha256>::new_from_slice(key.as_bytes())?;
    mac.update(&bytes);
    request = request.header(
      "x-t3-notify-signature",
      format!("sha256={}", hex::encode(mac.finalize().into_bytes())),
    );
  }
  let response = request.body(bytes).send().context("webhook request")?;
  let outcome = response
    .headers()
    .get("x-t3-hook-outcome")
    .and_then(|v| v.to_str().ok())
    .unwrap_or_default();
  ensure!(
    response.status() == 202 && matches!(outcome, "accepted" | "duplicate"),
    "No acknowledgement"
  );
  Ok(outcome.into())
}
