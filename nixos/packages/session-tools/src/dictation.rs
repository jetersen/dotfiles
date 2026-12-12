use super::*;
use signal_hook::{
  consts::{SIGINT, SIGTERM},
  flag,
};
use std::{
  os::unix::process::ExitStatusExt,
  process::{Child, Stdio},
  sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
  },
  thread,
  time::Instant,
};

fn notify(text: &str) {
  let _ = Command::new("notify-send")
    .args(["Dictation", text])
    .status();
}
fn media(args: &[&str]) -> Option<String> {
  let out = Command::new("timeout")
    .args(["2", "playerctl"])
    .args(args)
    .output()
    .ok()?;
  out
    .status
    .success()
    .then(|| String::from_utf8_lossy(&out.stdout).trim().to_owned())
}
struct Paused(Vec<String>);
impl Paused {
  fn pause() -> Self {
    Self(
      media(&["--list-all"])
        .unwrap_or_default()
        .lines()
        .map(|name| format!("--player={name}"))
        .filter(|s| {
          media(&[s, "status"]).as_deref() == Some("Playing") && media(&[s, "pause"]).is_some()
        })
        .collect(),
    )
  }
}
impl Drop for Paused {
  fn drop(&mut self) {
    for selector in &self.0 {
      if media(&[selector, "status"]).as_deref() == Some("Paused") {
        media(&[selector, "play"]);
      }
    }
  }
}

struct Process(Child);
impl Drop for Process {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

const FILTER: [&str; 5] = ["silence", "0", "1", "3.5", "0.5%"];
fn session(model: &Path, finish: &AtomicBool, cancel: &AtomicBool) -> Result<()> {
  let _paused = Paused::pause();
  let dir = tempfile::Builder::new()
    .prefix("dictation-")
    .tempdir_in(env::var("XDG_RUNTIME_DIR")?)?;
  let wav = dir.path().join("recording.wav");
  let mut recorder = Process(
    Command::new("rec")
      .args(["-q", "-r", "16000", "-c", "1", "-b", "16"])
      .arg(&wav)
      .args(FILTER)
      .spawn()?,
  );
  let start = Instant::now();
  let mut stopped = None;
  let mut ready = false;
  loop {
    if cancel.load(Ordering::Relaxed) {
      return Ok(());
    }
    if let Some(status) = recorder.0.try_wait()? {
      ensure!(
        status.success() || (stopped.is_some() && status.signal() == Some(SIGINT)),
        "Recording failed: {status}"
      );
      break;
    }
    if !ready {
      ensure!(
        start.elapsed() < Duration::from_secs(5),
        "Microphone timeout"
      );
      if wav.exists() {
        ready = true;
        notify("Listening. Stops after 3.5 seconds of silence. Press Super+T to finish sooner.");
      }
    }
    if let Some(when) = stopped {
      ensure!(
        Instant::now().duration_since(when) < Duration::from_secs(10),
        "Recorder shutdown timeout"
      );
    } else if finish.load(Ordering::Relaxed) || start.elapsed() >= Duration::from_secs(300) {
      let pid = rustix::process::Pid::from_raw(recorder.0.id() as i32).context("Missing PID")?;
      rustix::process::kill_process(pid, rustix::process::Signal::INT)?;
      stopped = Some(Instant::now());
    }
    thread::sleep(Duration::from_millis(15));
  }
  let audio = hound::WavReader::open(&wav)?;
  let spec = audio.spec();
  ensure!(
    spec.channels == 1 && spec.sample_rate == 16000 && spec.bits_per_sample == 16,
    "Unexpected WAV format"
  );
  if audio.duration() == 0 {
    notify("No speech detected.");
    return Ok(());
  }
  notify("Transcribing on the GPU…");
  let out = dir.path().join("transcript");
  let mut whisper = Process(
    Command::new("whisper-cli")
      .arg("-m")
      .arg(model)
      .arg("-f")
      .arg(wav)
      .args(["-l", "auto", "-nt", "-np", "-otxt", "-of"])
      .arg(&out)
      .stdout(Stdio::null())
      .spawn()?,
  );
  loop {
    if cancel.load(Ordering::Relaxed) {
      return Ok(());
    }
    if let Some(status) = whisper.0.try_wait()? {
      ensure!(status.success(), "Transcription failed");
      break;
    }
    thread::sleep(Duration::from_millis(50));
  }
  let text = fs::read_to_string(out.with_extension("txt"))?;
  if cancel.load(Ordering::Relaxed) {
    return Ok(());
  }
  if text.trim().is_empty() {
    notify("No speech detected.");
  } else if Command::new("wtype")
    .args(["--", text.trim()])
    .status()
    .is_ok_and(|s| s.success())
  {
    notify("Transcript inserted.");
  } else {
    notify("Automatic typing failed. Focus a text field and dictate again.");
  }
  Ok(())
}
pub fn run(model: &Path) -> Result<()> {
  let finish = Arc::new(AtomicBool::new(false));
  let cancel = Arc::new(AtomicBool::new(false));
  flag::register(SIGINT, finish.clone())?;
  flag::register(SIGTERM, cancel.clone())?;
  let result = session(model, &finish, &cancel);
  if cancel.load(Ordering::Relaxed) {
    return Ok(());
  }
  if result.is_err() {
    notify("Dictation failed. See journalctl --user -u dictation.");
  }
  result
}
