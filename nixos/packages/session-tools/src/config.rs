use super::*;
use toml_edit::{DocumentMut, Item, Table, TableLike};

fn current(path: &Path) -> Result<String> {
  if path.try_exists()? {
    Ok(fs::read_to_string(path)?)
  } else {
    Ok(String::new())
  }
}
fn parse(s: &str) -> Result<DocumentMut> {
  s.parse()
    .ok()
    .context("Invalid private TOML, leaving settings untouched")
}
fn table<'a>(parent: &'a mut dyn TableLike, key: &str) -> Result<&'a mut dyn TableLike> {
  if !parent.contains_key(key) {
    parent.insert(key, Item::Table(Table::new()));
  }
  parent
    .get_mut(key)
    .and_then(Item::as_table_like_mut)
    .context("Expected table in private settings")
}
fn overlay(dest: &mut dyn TableLike, src: &dyn TableLike) -> Result<()> {
  for (key, value) in src.iter() {
    if let Some(sub) = value.as_table_like() {
      overlay(table(dest, key)?, sub)?;
    } else if dest.get(key).map(ToString::to_string) != Some(value.to_string()) {
      dest.insert(key, value.clone());
    }
  }
  Ok(())
}
pub fn merge(target: &Path, template: &Path) -> Result<()> {
  let raw = current(target)?;
  let mut doc = parse(&raw)?;
  overlay(
    doc.as_table_mut(),
    parse(&fs::read_to_string(template)?)?.as_table(),
  )?;
  let new = doc.to_string();
  if new != raw {
    atomic(target, new.as_bytes())?;
  }
  Ok(())
}

#[derive(serde::Deserialize)]
struct Policy {
  remove: Vec<String>,
  servers: std::collections::BTreeMap<String, Server>,
}
#[derive(serde::Deserialize)]
struct Server {
  #[serde(rename = "type")]
  kind: String,
  #[serde(rename = "urlFile")]
  url_file: PathBuf,
}

pub fn mcp(policy: &str) -> Result<()> {
  let codex = env::var_os("CODEX_HOME")
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".codex"))
    .join("config.toml");
  reconcile(
    &codex,
    &home()?.join(".claude.json"),
    serde_json::from_str(policy)?,
  )
}

fn reconcile(codex: &Path, claude: &Path, policy: Policy) -> Result<()> {
  let raw = current(codex)?;
  let mut doc = parse(&raw)?;
  let servers = table(doc.as_table_mut(), "mcp_servers")?;
  let mut data: Value = if claude.try_exists()? {
    serde_json::from_slice(&fs::read(claude)?)
      .ok()
      .context("Invalid Claude settings")?
  } else {
    json!({})
  };
  let original = data.clone();
  let entries = data
    .as_object_mut()
    .context("Claude settings")?
    .entry("mcpServers")
    .or_insert(json!({}))
    .as_object_mut()
    .context("Claude servers")?;
  for key in policy.remove {
    servers.remove(&key);
    entries.remove(&key);
  }
  for (name, server) in policy.servers {
    let url = fs::read_to_string(server.url_file)?;
    let url = url.trim();
    ensure!(!url.is_empty(), "Missing MCP endpoint");
    let a = table(servers, &name)?;
    let b = entries
      .entry(name)
      .or_insert(json!({}))
      .as_object_mut()
      .context("Claude server")?;
    for k in ["command", "args", "cwd"] {
      a.remove(k);
      b.remove(k);
    }
    if a.get("url").and_then(Item::as_str) != Some(url) {
      a.insert("url", toml_edit::value(url));
    }
    b.insert("type".into(), json!(server.kind));
    b.insert("url".into(), json!(url));
  }
  let text = doc.to_string();
  if text != raw {
    atomic(codex, text.as_bytes())?;
  }
  if data != original {
    atomic(claude, format!("{data:#}\n").as_bytes())?;
  }
  Ok(())
}

#[test]
fn preserves_private_values_and_is_repeatable() -> Result<()> {
  use std::os::unix::fs::MetadataExt;
  let tmp = tempfile::tempdir()?;
  let path = tmp.path().join("settings");
  let template = tmp.path().join("template");
  fs::write(
    &path,
    "# private\ntoken='keep'\n[vector]\nenabled=false\n[vector.embeddings]\nlocal=42\n",
  )?;
  fs::write(
    &template,
    "[vector]\nenabled=true\n[vector.embeddings]\nmodel='nomic'\n",
  )?;
  merge(&path, &template)?;
  let first = path.metadata()?;
  merge(&path, &template)?;
  assert_eq!(path.metadata()?.ino(), first.ino());
  assert_eq!(first.mode() & 0o777, 0o600);
  let text = current(&path)?;
  assert!(text.contains("# private"));
  let d = parse(&text)?;
  assert_eq!(d["token"].as_str(), Some("keep"));
  assert_eq!(d["vector"]["embeddings"]["local"].as_integer(), Some(42));
  assert_eq!(d["vector"]["enabled"].as_bool(), Some(true));
  let claude = tmp.path().join("claude");
  fs::write(
    &claude,
    r#"{"mcpServers":{"gone":{},"test":{"command":"obsolete","local":1}}}"#,
  )?;
  fs::write(&template, "https://example.test")?;
  reconcile(
    &path,
    &claude,
    serde_json::from_value(
      json!({"remove":["gone"],"servers":{"test":{"type":"http","urlFile":template}}}),
    )?,
  )?;
  assert_eq!(
    serde_json::from_str::<Value>(&current(&claude)?)?["mcpServers"],
    json!({"test":{"type":"http","url":"https://example.test","local":1}})
  );
  assert_eq!(
    parse(&current(&path)?)?["mcp_servers"]["test"]["url"].as_str(),
    Some("https://example.test")
  );
  Ok(())
}
