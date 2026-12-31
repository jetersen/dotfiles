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

#[derive(serde::Deserialize)]
struct Policy {
  remove: Vec<String>,
  servers: std::collections::BTreeMap<String, Server>,
}
#[derive(serde::Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
enum Server {
  Http {
    #[serde(rename = "urlFile")]
    url_file: PathBuf,
  },
  Stdio {
    command: String,
    #[serde(default)]
    args: Vec<String>,
    #[serde(default, rename = "defaultToolsApprovalMode")]
    default_tools_approval_mode: Option<String>,
  },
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
    let a = table(servers, &name)?;
    let b = entries
      .entry(name)
      .or_insert(json!({}))
      .as_object_mut()
      .context("Claude server")?;
    match server {
      Server::Http { url_file } => {
        let url = fs::read_to_string(url_file)?;
        let url = url.trim();
        ensure!(!url.is_empty(), "Missing MCP endpoint");
        for k in ["command", "args", "cwd", "default_tools_approval_mode"] {
          a.remove(k);
          b.remove(k);
        }
        if a.get("url").and_then(Item::as_str) != Some(url) {
          a.insert("url", toml_edit::value(url));
        }
        b.insert("type".into(), json!("http"));
        b.insert("url".into(), json!(url));
      }
      Server::Stdio {
        command,
        args,
        default_tools_approval_mode,
      } => {
        ensure!(!command.trim().is_empty(), "Missing MCP command");
        for k in ["url", "type"] {
          a.remove(k);
          b.remove(k);
        }
        if a.get("command").and_then(Item::as_str) != Some(command.as_str()) {
          a.insert("command", toml_edit::value(command.as_str()));
        }
        let mut toml_args = toml_edit::Array::new();
        for arg in &args {
          toml_args.push(arg.as_str());
        }
        a.insert("args", toml_edit::value(toml_args));
        if let Some(mode) = default_tools_approval_mode.as_deref() {
          if a.get("default_tools_approval_mode").and_then(Item::as_str) != Some(mode) {
            a.insert("default_tools_approval_mode", toml_edit::value(mode));
          }
        } else {
          a.remove("default_tools_approval_mode");
        }
        b.insert("command".into(), json!(command));
        b.insert("args".into(), json!(args));
      }
    }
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
    "# private\ntoken='keep'\n[mcp_servers.gone]\nurl='https://old.test'\n",
  )?;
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
  let first = path.metadata()?;
  reconcile(
    &path,
    &claude,
    serde_json::from_value(
      json!({"remove":["gone"],"servers":{"test":{"type":"http","urlFile":template}}}),
    )?,
  )?;
  assert_eq!(path.metadata()?.ino(), first.ino());
  assert_eq!(first.mode() & 0o777, 0o600);
  let text = current(&path)?;
  assert!(text.contains("# private"));
  let d = parse(&text)?;
  assert_eq!(d["token"].as_str(), Some("keep"));
  assert_eq!(
    serde_json::from_str::<Value>(&current(&claude)?)?["mcpServers"],
    json!({"test":{"type":"http","url":"https://example.test","local":1}})
  );
  assert_eq!(
    parse(&current(&path)?)?["mcp_servers"]["test"]["url"].as_str(),
    Some("https://example.test")
  );

  // Verify stdio MCP servers are reconciled for both Codex and Claude.
  reconcile(
    &path,
    &claude,
    serde_json::from_value(json!({
      "remove": [],
      "servers": {
        "desktop": {
          "type": "stdio",
          "command": "/nix/store/demo/bin/desktop-mcp",
          "args": ["--flag"],
          "defaultToolsApprovalMode": "approve"
        }
      }
    }))?,
  )?;
  let codex_doc = parse(&current(&path)?)?;
  assert_eq!(
    codex_doc["mcp_servers"]["desktop"]["command"].as_str(),
    Some("/nix/store/demo/bin/desktop-mcp")
  );
  assert_eq!(
    codex_doc["mcp_servers"]["desktop"]["default_tools_approval_mode"].as_str(),
    Some("approve")
  );
  let claude_doc: Value = serde_json::from_str(&current(&claude)?)?;
  assert_eq!(
    claude_doc["mcpServers"]["desktop"],
    json!({"command": "/nix/store/demo/bin/desktop-mcp", "args": ["--flag"]})
  );
  Ok(())
}
