use super::*;
use chrono::{DateTime, SecondsFormat, Utc};
use rusqlite::{Connection, OpenFlags, backup::Backup};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::{
  collections::{BTreeMap, BTreeSet},
  io, thread,
};

pub fn open(path: &Path) -> Result<Connection> {
  let db = Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
  db.busy_timeout(Duration::from_secs(30))?;
  Ok(db)
}

pub fn snapshot(source: &Path, target: &Path) -> Result<()> {
  let dir = target.parent().context("missing target directory")?;
  let stage = tempfile::tempdir_in(dir)?;
  let dest = stage.path().join("snapshot");
  let mut counts = json!({});
  {
    let source = open(source)?;
    // Establish a read snapshot before copying so concurrent WAL writes cannot restart the backup.
    source.execute_batch("BEGIN; SELECT count(*) FROM sqlite_schema;")?;
    let mut db = Connection::open(&dest)?;
    Backup::new(&source, &mut db)?.run_to_completion(1024, Duration::from_millis(50), None)?;
    drop(source);
    ensure!(
      db.query_one("PRAGMA quick_check", [], |r| r.get::<_, String>(0))? == "ok",
      "Invalid snapshot"
    );
    db.pragma_update(None, "journal_mode", "DELETE")?;
    for name in [
      "projection_projects",
      "orchestration_v2_projection_threads",
      "orchestration_v2_projection_messages",
    ] {
      counts[name] = json!(
        db.query_one(&format!("SELECT count(*) FROM {name}"), [], |r| r
          .get::<_, i64>(0))?
      );
    }
  }
  let mut hash = Sha256::new();
  let mut file = fs::File::open(&dest)?;
  let mut buffer = [0; 65536];
  loop {
    let n = io::Read::read(&mut file, &mut buffer)?;
    if n == 0 {
      break;
    }
    hash.update(&buffer[..n]);
  }
  let manifest = json!({
    "database": target.file_name().and_then(|v| v.to_str()),
    "counts": counts,
    "sha256": hex::encode(hash.finalize())
  });
  fs::rename(dest, target)?;
  atomic(
    &dir.join("snapshot-manifest.json"),
    manifest.to_string().as_bytes(),
  )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Thread {
  id: String,
  title: String,
  created_at: String,
  updated_at: String,
  settled_override: Option<String>,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Message {
  id: String,
  role: String,
  created_at: String,
  #[serde(default)]
  text: String,
  #[serde(default)]
  streaming: bool,
}

fn timestamp(s: &str) -> Result<f64> {
  Ok(DateTime::parse_from_rfc3339(s)?.timestamp_micros() as f64 / 1e6)
}
fn conversation(t: &Thread, messages: Vec<Message>, environment: &str) -> Result<Option<Value>> {
  if messages.iter().any(|m| m.streaming) {
    return Ok(None);
  }
  let mut map = json!({});
  let mut previous: Option<String> = None;
  for m in messages {
    if !matches!(m.role.as_str(), "user" | "assistant") || m.text.trim().is_empty() {
      continue;
    }
    let text = if let Some(parent) = &previous {
      map[parent]["children"] = json!([m.id]);
      m.text
    } else {
      format!(
        "Original T3 thread: t3-thread://v2/{environment}/{}\n\n{}",
        t.id, m.text
      )
    };
    map[&m.id] = json!({
      "id": m.id, "parent": previous, "children": [],
      "message": {
        "id": m.id, "author": {"role": m.role},
        "create_time": timestamp(&m.created_at)?,
        "content": {"content_type": "text", "parts": [text]}
      }
    });
    previous = Some(m.id);
  }
  if previous.is_none() {
    return Ok(None);
  }
  let state = if t.settled_override.as_deref() == Some("settled") {
    "marked settled"
  } else {
    "review in T3"
  };
  Ok(Some(json!({
    "id": format!("t3-{}", t.id),
    "title": format!("[T3: {state}] {}", t.title),
    "create_time": timestamp(&t.created_at)?,
    "update_time": timestamp(&t.updated_at)?,
    "mapping": map,
    "current_node": previous
  })))
}

const API: &str = "http://127.0.0.1:8120/sessions/api/v1";
fn import(batch: &[&Value], replace: &[&str]) -> Result<Value> {
  let dir = tempfile::tempdir()?;
  fs::write(
    dir.path().join("conversations.json"),
    serde_json::to_vec(batch)?,
  )?;
  ensure!(
    Command::new("zip")
      .current_dir(dir.path())
      .args(["-q", "batch.zip", "conversations.json"])
      .status()?
      .success(),
    "Archive failed"
  );
  let mut cmd = Command::new("curl");
  cmd.current_dir(dir.path()).args([
    "-q",
    "-fsS",
    "--max-time",
    "180",
    "-H",
    "Origin: http://127.0.0.1:8120",
    "-F",
    "file=@batch.zip;filename=conversations.zip;type=application/zip",
  ]);
  for id in replace {
    cmd.args(["--url-query", &format!("replace={id}")]);
  }
  let response = cmd.arg(format!("{API}/import/chatgpt")).output()?;
  ensure!(response.status.success(), "AgentsView import failed");
  Ok(serde_json::from_slice(&response.stdout)?)
}

fn submit(
  batch: &[Value],
  mut send: impl FnMut(&[&Value], &[&str]) -> Result<Value>,
) -> Result<()> {
  let response = send(&batch.iter().collect::<Vec<_>>(), &[])?;
  let errors = response["errors"]
    .as_u64()
    .context("Missing import status")?;
  if errors == 0 {
    return Ok(());
  }
  let refusals = response["refusals"]
    .as_array()
    .context("Missing refusal list")?;
  ensure!(refusals.len() as u64 == errors, "Unaccounted import errors");
  // Only retry derived T3 records in this exact batch. Never resurrect a trashed copy.
  let mut seen = BTreeSet::new();
  let mut retry = Vec::new();
  let mut ids = Vec::new();
  for refusal in refusals {
    let sid = refusal["session_id"]
      .as_str()
      .context("Missing session ID")?;
    ensure!(
      sid.starts_with("chatgpt:t3-") && seen.insert(sid),
      "Unexpected session ID"
    );
    let item = batch
      .iter()
      .find(|item| item["id"] == sid["chatgpt:".len()..])
      .context("Refusal outside batch")?;
    match refusal["reason"].as_str() {
      Some("trashed") => continue,
      Some("diverged" | "shorter_export") => {
        retry.push(item);
        ids.push(sid);
      }
      _ => bail!("Unrecognized import error"),
    }
  }
  if !retry.is_empty() {
    ensure!(send(&retry, &ids)?["errors"] == 0, "Replacement failed");
  }
  Ok(())
}

pub fn index() -> Result<()> {
  for attempt in 0..90 {
    if Command::new("curl")
      .args([
        "-q",
        "-fs",
        "--max-time",
        "2",
        "-o",
        "/dev/null",
        &format!("{API}/stats"),
      ])
      .status()?
      .success()
    {
      break;
    }
    ensure!(attempt < 89, "AgentsView unavailable");
    thread::sleep(Duration::from_secs(2));
  }
  let source = userdata()?;
  let environment = fs::read_to_string(source.join("environment-id"))?;
  let cursor = PathBuf::from(env::var("AGENTSVIEW_DATA_DIR")?).join("t3-import-cursor");
  let since = if cursor.try_exists()? {
    fs::read_to_string(&cursor)?
  } else {
    String::new()
  };
  let db = open(&source.join("statev2.sqlite"))?;
  // Edits during import must be picked up on the next pass.
  let until = Utc::now().to_rfc3339_opts(SecondsFormat::Millis, true);
  let rows = db
    .prepare(
      "SELECT payload_json FROM orchestration_v2_projection_threads
    WHERE deleted_at IS NULL AND (updated_at > ?1 OR thread_id IN
    (SELECT thread_id FROM orchestration_v2_projection_messages WHERE updated_at > ?1))
    ORDER BY thread_id",
    )?
    .query_map([since.trim()], |r| r.get::<_, String>(0))?
    .collect::<rusqlite::Result<Vec<_>>>()?;
  let mut query = db.prepare(
    "SELECT payload_json FROM orchestration_v2_projection_messages
     WHERE thread_id=? ORDER BY created_at,message_id",
  )?;
  let mut exported = 0;
  for chunk in rows.chunks(50) {
    let mut batch = Vec::new();
    for row in chunk {
      let t: Thread = serde_json::from_str(row)?;
      let messages = query
        .query_map([&t.id], |r| r.get::<_, String>(0))?
        .map(|s| Ok(serde_json::from_str(&s?)?))
        .collect::<Result<_>>()?;
      if let Some(item) = conversation(&t, messages, environment.trim())? {
        batch.push(item);
      }
    }
    if !batch.is_empty() {
      submit(&batch, import)?;
      exported += batch.len();
    }
  }
  let counts = db.query_one(
    "SELECT count(*), count(*) FILTER(WHERE json_extract(payload_json,'$.settledOverride')='settled')
     FROM orchestration_v2_projection_threads WHERE deleted_at IS NULL",
    [], |r| Ok((r.get::<_,i64>(0)?, r.get::<_,i64>(1)?))
  )?;
  let now = Utc::now();
  let metrics = BTreeMap::from([
    (
      "agent_session_index_last_success_timestamp_seconds",
      now.timestamp(),
    ),
    ("agent_t3_threads_total", counts.0),
    ("agent_t3_threads_explicitly_settled", counts.1),
  ]);
  atomic(&cursor, until.as_bytes())?;
  if let Err(error) = report("agent-session-indexer", metrics) {
    eprintln!("Warning: metric export failed after import: {error:#}");
  }
  println!("Imported {exported} conversations");
  Ok(())
}

pub fn report(service: &str, values: BTreeMap<&str, i64>) -> Result<()> {
  let stamp = Utc::now()
    .timestamp_nanos_opt()
    .context("Invalid timestamp")?
    .to_string();
  let metrics = values
    .into_iter()
    .map(|(name, value)| {
      json!({
        "name": name,
        "gauge": {"dataPoints": [{"asDouble": value, "timeUnixNano": stamp}]}
      })
    })
    .collect::<Vec<_>>();
  let payload = json!({"resourceMetrics": [{
    "resource": {"attributes": [
      {"key": "service.name", "value": {"stringValue": service}},
      {"key": "host.name", "value": {"stringValue": "rocket"}}
    ]},
    "scopeMetrics": [{"metrics": metrics}]
  }]});
  ensure!(
    Command::new("curl")
      .args([
        "-q",
        "-fsS",
        "--max-time",
        "10",
        "--json",
        &payload.to_string(),
        "http://192.168.1.23:4318/v1/metrics"
      ])
      .status()?
      .success(),
    "Metric export failed"
  );
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn wal_snapshot_restores_and_verifies() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("source");
    let db = Connection::open(&path)?;
    db.execute_batch(
      "PRAGMA journal_mode=WAL;
      CREATE TABLE projection_projects(id);
      CREATE TABLE orchestration_v2_projection_threads(id);
      CREATE TABLE orchestration_v2_projection_messages(text);
      INSERT INTO orchestration_v2_projection_messages VALUES ('kept');",
    )?;
    let dest = dir.path().join("restored");
    snapshot(&path, &dest)?;
    let manifest: Value =
      serde_json::from_slice(&fs::read(dir.path().join("snapshot-manifest.json"))?)?;
    assert_eq!(
      manifest["sha256"],
      hex::encode(Sha256::digest(fs::read(&dest)?))
    );
    assert_eq!(
      manifest["counts"]["orchestration_v2_projection_messages"],
      1
    );
    assert_eq!(
      open(&dest)?.query_one(
        "SELECT text FROM orchestration_v2_projection_messages",
        [],
        |r| r.get::<_, String>(0)
      )?,
      "kept"
    );
    assert!(!dir.path().join("restored-wal").exists());
    Ok(())
  }
  #[test]
  fn only_replace_diverged_members_of_this_batch() -> Result<()> {
    let batch = [json!({"id":"t3-a"}), json!({"id":"t3-b"})];
    let mut calls = 0;
    submit(&batch, |items, replace| {
      calls += 1;
      if replace.is_empty() {
        return Ok(json!({"errors": 2, "refusals": [
          {"session_id": "chatgpt:t3-a", "reason": "trashed"},
          {"session_id": "chatgpt:t3-b", "reason": "diverged"}
        ]}));
      }
      assert_eq!(items, [&batch[1]]);
      assert_eq!(replace, ["chatgpt:t3-b"]);
      Ok(json!({"errors":0}))
    })?;
    assert_eq!(calls, 2);
    for id in ["chatgpt:t3-other", "chatgpt:t3-a"] {
      assert!(
        submit(&batch, |_, _| Ok(
          json!({"errors":1,"refusals":[{"session_id":id,"reason":"shorter_export"}]})
        ))
        .is_err()
      );
    }
    Ok(())
  }
}
