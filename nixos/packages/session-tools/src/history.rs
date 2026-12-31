use super::*;
use chrono::Utc;
use rusqlite::{Connection, OpenFlags, backup::Backup};
use sha2::{Digest, Sha256};
use std::{collections::BTreeMap, io};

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

const DEFAULT_OTLP_METRICS_ENDPOINT: &str = "http://192.168.1.23:4318/v1/metrics";

fn resolve_host_name(explicit: Option<&str>) -> String {
  if let Some(host) = explicit.map(str::trim).filter(|s| !s.is_empty()) {
    return host.to_owned();
  }
  if let Ok(raw) = fs::read_to_string("/proc/sys/kernel/hostname") {
    let trimmed = raw.trim();
    if !trimmed.is_empty() {
      return trimmed.to_owned();
    }
  }
  if let Ok(raw) = env::var("HOSTNAME") {
    let trimmed = raw.trim();
    if !trimmed.is_empty() {
      return trimmed.to_owned();
    }
  }
  "unknown".to_owned()
}

fn build_metrics_payload(
  service: &str,
  host: &str,
  stamp: &str,
  values: BTreeMap<&str, i64>,
) -> Value {
  let metrics = values
    .into_iter()
    .map(|(name, value)| {
      json!({
        "name": name,
        "gauge": {"dataPoints": [{"asDouble": value, "timeUnixNano": stamp}]}
      })
    })
    .collect::<Vec<_>>();
  json!({"resourceMetrics": [{
    "resource": {"attributes": [
      {"key": "service.name", "value": {"stringValue": service}},
      {"key": "host.name", "value": {"stringValue": host}}
    ]},
    "scopeMetrics": [{"metrics": metrics}]
  }]})
}

pub fn report(service: &str, host: Option<&str>, values: BTreeMap<&str, i64>) -> Result<()> {
  let stamp = Utc::now()
    .timestamp_nanos_opt()
    .context("Invalid timestamp")?
    .to_string();
  let host_name = resolve_host_name(host);
  let payload = build_metrics_payload(service, &host_name, &stamp, values);
  let endpoint = env::var("OTEL_EXPORTER_OTLP_METRICS_ENDPOINT")
    .ok()
    .filter(|s| !s.trim().is_empty())
    .unwrap_or_else(|| DEFAULT_OTLP_METRICS_ENDPOINT.to_owned());
  ensure!(
    Command::new("curl")
      .args([
        "-q",
        "-fsS",
        "--max-time",
        "10",
        "--json",
        &payload.to_string(),
        &endpoint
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
  fn metrics_payload_uses_dynamic_host_name() {
    let payload = build_metrics_payload(
      "agent-backup",
      "minisforum",
      "1234567890",
      BTreeMap::from([("agent_backup_last_success_timestamp_seconds", 42)]),
    );
    let attrs = payload["resourceMetrics"][0]["resource"]["attributes"]
      .as_array()
      .unwrap();
    assert!(
      attrs
        .iter()
        .any(|attr| { attr["key"] == "host.name" && attr["value"]["stringValue"] == "minisforum" })
    );
    assert_eq!(resolve_host_name(Some(" custom-box ")), "custom-box");
  }
}
