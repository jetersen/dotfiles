use super::*;
use std::{
  io::{BufRead, BufReader},
  os::unix::{fs::symlink, net::UnixStream},
};

pub fn watch(codes: &str) -> Result<()> {
  let root = PathBuf::from(env::var("XDG_RUNTIME_DIR")?).join("espanso-niri");
  fs::create_dir_all(root.join("config"))?;
  if !root.join("match").is_symlink() && !root.join("match").exists() {
    symlink(home()?.join(".config/espanso/match"), root.join("match"))?;
  }
  let mut socket = UnixStream::connect(env::var("NIRI_SOCKET")?)?;
  socket.write_all(b"\"EventStream\"\n")?;
  let mut lines = BufReader::new(socket).lines();
  let first = lines.next().context("Missing handshake")??;
  ensure!(
    serde_json::from_str::<Value>(&first)? == json!({"Ok":"Handled"}),
    "Niri rejected stream"
  );
  let codes: Vec<_> = codes.split(',').collect();
  let mut ready = false;
  for line in lines {
    let event: Value = serde_json::from_str(&line?)?;
    let snapshot = event.get("KeyboardLayoutsChanged");
    let idx = if let Some(s) = snapshot {
      let layouts = &s["keyboard_layouts"];
      ensure!(
        layouts["names"].as_array().map(Vec::len) == Some(codes.len()),
        "Unexpected layout count"
      );
      &layouts["current_idx"]
    } else if let Some(s) = event.get("KeyboardLayoutSwitched") {
      &s["idx"]
    } else {
      continue;
    };
    let index = idx.as_u64().context("Missing index")? as usize;
    write(&root, codes.get(index).context("Unknown layout")?)?;
    if snapshot.is_some() && !ready {
      ensure!(
        Command::new("systemd-notify")
          .arg("--ready")
          .status()?
          .success(),
        "Readiness notification failed"
      );
      ready = true;
    }
  }
  bail!("Niri disconnected")
}

fn write(root: &Path, code: &str) -> Result<()> {
  let picker = root.parent().unwrap().join("espanso-picker");
  fs::create_dir_all(&picker)?;
  let lock = fs::File::options()
    .create(true)
    .append(true)
    .open(picker.join("lock"))?;
  lock.lock()?;
  let data = json!({
    "keyboard_layout": {"layout": code},
    "enable": !picker.join("resume").try_exists()?,
    "backend": "clipboard",
    "search_shortcut": "off",
    "toggle_key": "OFF",
    "show_notifications": false,
    "show_icon": false,
    "preserve_clipboard": true
  });
  let target = root.join("config/default.yml");
  if target.try_exists()?
    && serde_json::from_slice::<Value>(&fs::read(&target)?)
      .ok()
      .as_ref()
      == Some(&data)
  {
    return Ok(());
  }
  atomic(&target, format!("{data}\n").as_bytes())
}

#[test]
fn layout_changes_respect_picker_lock() -> Result<()> {
  let tmp = tempfile::tempdir()?;
  let dir = tmp.path().join("espanso-niri");
  write(&dir, "us")?;
  fs::write(tmp.path().join("espanso-picker/resume"), "")?;
  write(&dir, "dk")?;
  let config: Value = serde_json::from_slice(&fs::read(dir.join("config/default.yml"))?)?;
  assert_eq!(config["keyboard_layout"]["layout"], "dk");
  assert_eq!(config["enable"], false);
  Ok(())
}
