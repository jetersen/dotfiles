use super::*;
use adapters::State;
use std::{
  io::{BufRead, BufReader},
  net::TcpListener,
  os::unix::fs::PermissionsExt,
  thread,
};

fn tool(name: &str) -> PathBuf {
  std::env::split_paths(&std::env::var_os("PATH").unwrap())
    .map(|p| p.join(name))
    .find(|p| p.is_file())
    .unwrap()
}
fn fixture() -> Result<(tempfile::TempDir, Config)> {
  let tmp = tempfile::tempdir()?;
  let dir = tmp.path();
  fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
  let config = dir.join("config.json");
  atomic(
    &config,
    &json!({
      "jobId":"test","watchId":uuid::Uuid::new_v4(),"threadId":"thread","projectId":"project","scheduledTaskId":"task:1",
      "stateDirectory":dir,"systemctl":tool("false"),"adapterCommand":[tool("cat"),dir.join("status")],
      "endpointCommand":[tool("cat"),dir.join("endpoint")],"httpTimeout":1
    }),
  )?;
  Ok((tmp, Config::load(&config)?))
}
fn script(dir: &Path, body: &str) -> Result<PathBuf> {
  let path = dir.join("systemctl");
  fs::write(
    &path,
    format!("#!{}\nset -eu\n{body}\n", tool("bash").display()),
  )?;
  fs::set_permissions(&path, fs::Permissions::from_mode(0o700))?;
  Ok(path)
}

#[test]
fn observation_failure_is_durable_and_distinct() -> Result<()> {
  let (tmp, c) = fixture()?;
  let dir = tmp.path();
  let status = dir.join("status");
  atomic(
    &status,
    &json!({"state":"succeeded","jobId":"other","exitCode":0,"completionValid":true}),
  )?;
  assert!(watch::tick(&c).is_err());
  atomic(&status, &json!({"jobId":"test","state":"running"}))?;
  watch::tick(&c)?;
  assert!(!dir.join("observation-failures.json").exists());
  fs::remove_file(status)?;
  for _ in 0..2 {
    assert!(watch::tick(&c).is_err());
    assert!(!dir.join("pending-terminal.json").exists());
  }
  assert!(watch::tick(&c).is_err());
  let pending = read(&dir.join("pending-terminal.json"))?;
  assert_eq!(pending["event"], "observation_failed");
  assert_eq!(pending["status"], "unknown");
  assert_eq!(pending["consecutiveFailures"], 3);
  Ok(())
}

#[test]
fn incomplete_success_cannot_trigger_followup_or_delivery_as_success() -> Result<()> {
  let (tmp, mut c) = fixture()?;
  c.then_command = Some(vec![tool("false").display().to_string()]);
  atomic(
    &tmp.path().join("status"),
    &json!({"jobId":"test","state":"succeeded","exitCode":0}),
  )?;
  assert!(watch::tick(&c).is_err());
  let event = read(&tmp.path().join("pending-terminal.json"))?;
  assert_eq!(event["status"], "failed");
  assert_eq!(event["reason"], "invalid_completion");
  Ok(())
}

#[test]
fn retries_identical_signed_bytes_then_only_retries_timer_cleanup() -> Result<()> {
  use hmac::{Hmac, KeyInit, Mac};
  let (tmp, mut c) = fixture()?;
  let dir = tmp.path();
  let key = "synthetic-key-for-loopback-testing";
  let listener = TcpListener::bind("127.0.0.1:0")?;
  atomic(
    &dir.join("endpoint"),
    &json!({"url":format!("http://{}/token",listener.local_addr()?),"signingKey":key}),
  )?;
  atomic(
    &dir.join("status"),
    &json!({"jobId":"test","state":"succeeded","completionValid":true,"exitCode":0,"secret":"omit-me"}),
  )?;
  let receiver = thread::spawn(move || -> Result<()> {
    let mut previous = None;
    for outcome in ["rejected", "duplicate"] {
      let (mut client, _) = listener.accept()?;
      client.set_read_timeout(Some(Duration::from_secs(2)))?;
      let mut stream = BufReader::new(&client);
      let headers = stream
        .by_ref()
        .lines()
        .map_while(|line| line.ok().filter(|s| !s.is_empty()))
        .map(|line| line.to_lowercase())
        .collect::<Vec<_>>();
      let n: usize = headers
        .iter()
        .find_map(|line| line.strip_prefix("content-length: "))
        .unwrap()
        .parse()?;
      let mut body = vec![0; n];
      stream.read_exact(&mut body)?;
      let mut mac = Hmac::<Sha256>::new_from_slice(key.as_bytes())?;
      mac.update(&body);
      assert!(headers.contains(&format!(
        "x-t3-notify-signature: sha256={}",
        hex::encode(mac.finalize().into_bytes())
      )));
      assert!(!std::str::from_utf8(&body)?.contains("omit-me"));
      if let Some(first) = previous.replace(body.clone()) {
        assert_eq!(first, body);
      }
      write!(
        client,
        "HTTP/1.1 202 Accepted\r\nx-t3-hook-outcome: {outcome}\r\ncontent-length: 0\r\n\r\n"
      )?;
    }
    Ok(())
  });
  assert!(watch::tick(&c).is_err());
  assert!(dir.join("pending-terminal.json").exists() && !dir.join("notified.json").exists());
  fs::remove_file(dir.join("status"))?;
  assert!(watch::tick(&c).is_err());
  assert_eq!(read(&dir.join("notified.json"))?["outcome"], "duplicate");
  receiver.join().unwrap()?;
  fs::remove_file(dir.join("endpoint"))?;
  c.systemctl = script(dir, "echo LoadState=not-found")?;
  watch::tick(&c)?;
  c.owner.job_id = "other".into();
  assert!(watch::tick(&c).is_err());
  Ok(())
}

#[test]
fn rejects_insecure_origins_and_unsafe_state() -> Result<()> {
  for origin in [
    "https://EXAMPLE.com",
    "http://host",
    "https://host/",
    "https://a@b",
    "https://host?q=x",
  ] {
    assert!(endpoint::https(origin).is_err());
  }
  let (tmp, mut c) = fixture()?;
  for url in [
    "http://localhost:123/x",
    "http://127.0.0.2:90/x",
    "http://127.0.0.1:123/x?q=1",
    "https://example.com/x",
  ] {
    atomic(&tmp.path().join("endpoint"), &json!({"url":url}))?;
    assert!(endpoint::resolve(&c).is_err());
  }
  c.https_origin = Some("https://example.com".into());
  endpoint::resolve(&c)?;
  c.https_origin = Some("https://other.example.com".into());
  assert!(endpoint::resolve(&c).is_err());
  fs::set_permissions(tmp.path(), fs::Permissions::from_mode(0o755))?;
  assert!(watch::tick(&c).is_err());
  Ok(())
}

#[test]
fn local_resolver_checks_listener_database_and_task_contract() -> Result<()> {
  let (tmp, mut c) = fixture()?;
  let socket = TcpListener::bind("127.0.0.1:0")?;
  let path = tmp.path().join("db");
  let db = rusqlite::Connection::open(&path)?;
  db.execute_batch("CREATE TABLE scheduled_tasks(task_id,project_id,thread_id,enabled,webhook_token,webhook_secret,schedule_json)")?;
  let mut schedule = json!({"type":"webhook","dedupe":{"replayKey":"{{body.eventId}}"},"filters":[
    {"op":"equals","path":"body.watchId","value":c.owner.watch_id},
    {"op":"equals","path":"body.jobId","value":"test"},
    {"op":"in","path":"body.event","value":["job_terminal","observation_failed"]}]});
  db.execute(
    "INSERT INTO scheduled_tasks VALUES('task:1','project','thread',1,'token',NULL,?)",
    [schedule.to_string()],
  )?;
  c.systemctl = script(
    tmp.path(),
    &format!(
      "echo LoadState=loaded\necho ActiveState=active\necho MainPID={}",
      std::process::id()
    ),
  )?;
  c.endpoint_command = None;
  c.t3_compatibility = Some(serde_json::from_value(
    json!({"database":path,"origin":format!("http://{}",socket.local_addr()?),"runtimeUnit":"test.service"}),
  )?);
  endpoint::resolve(&c)?;
  c.owner.thread_id = "different".into();
  assert!(endpoint::resolve(&c).is_err());
  c.owner.thread_id = "thread".into();
  schedule["signature"] =
    json!({"header":"x-t3-notify-signature","encoding":"hex","prefix":"sha256="});
  db.execute(
    "UPDATE scheduled_tasks SET schedule_json=?",
    [schedule.to_string()],
  )?;
  assert!(endpoint::resolve(&c).is_err());
  db.execute(
    "UPDATE scheduled_tasks SET webhook_secret='synthetic-key-for-loopback-testing'",
    [],
  )?;
  endpoint::resolve(&c)?;
  schedule["filters"] = json!([]);
  db.execute(
    "UPDATE scheduled_tasks SET schedule_json=?",
    [schedule.to_string()],
  )?;
  assert!(endpoint::resolve(&c).is_err());
  drop(socket);
  db.execute("UPDATE scheduled_tasks SET schedule_json='{}'", [])?;
  assert!(endpoint::resolve(&c).is_err());
  Ok(())
}

#[test]
fn record_survives_collection_and_requires_validated_result() -> Result<()> {
  for (program, valid, state) in [
    ("false", true, State::Failed),
    ("true", false, State::Failed),
    ("true", true, State::Succeeded),
  ] {
    let (tmp, mut c) = fixture()?;
    c.job = serde_json::from_value(
      json!({"jobRecord":tmp.path().join("record"),"jobCommand":[tool(program)],
      "resultCommand":[tool("echo"),json!({"completionValid":valid}).to_string()]}),
    )?;
    job::run(&c)?;
    assert_eq!(job::status(&c)?.state, state);
    assert!(job::run(&c).is_err());
    c.owner.job_id = "new".into();
    assert!(job::status(&c).is_err());
  }
  Ok(())
}

#[test]
fn subprocess_limits_are_enforced() {
  assert!(
    capture(
      Command::new("bash").args(["-c", "sleep 10 & wait"]),
      Duration::from_millis(50),
      100
    )
    .is_err()
  );
  assert!(
    capture(
      Command::new("echo").arg("too large"),
      Duration::from_secs(1),
      5
    )
    .is_err()
  );
}

#[test]
fn old_receipts_and_expired_events_cannot_redeliver() -> Result<()> {
  let (tmp, mut c) = fixture()?;
  let dir = tmp.path();
  let pending = dir.join("pending-terminal.json");
  atomic(
    &dir.join("status"),
    &json!({"jobId":"test","state":"cancelled"}),
  )?;
  assert!(watch::tick(&c).is_err());
  let mut event = read(&pending)?;
  assert_eq!(event["status"], "cancelled");
  event["observedAtUtc"] = json!((Utc::now() - chrono::Duration::days(7)).to_rfc3339());
  atomic(&pending, &event)?;
  c.systemctl = script(dir, "echo LoadState=not-found")?;
  assert!(watch::tick(&c).is_err());
  event.as_object_mut().unwrap().remove("eventId");
  event["eventId"] = json!(digest(&event));
  atomic(&pending, &event)?;
  watch::tick(&c)?;
  assert!(!dir.join("notified.json").exists());
  atomic(
    &dir.join("notified.json"),
    &json!({"owner":c.owner,"eventId":"different","outcome":"accepted"}),
  )?;
  assert!(watch::tick(&c).is_err());
  Ok(())
}
