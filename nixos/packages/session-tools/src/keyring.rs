use super::*;
use dbus::{
  Path as ObjectPath,
  arg::Variant,
  blocking::{Connection, stdintf::org_freedesktop_dbus::Properties},
};
use zeroize::Zeroizing;

const SERVICE: &str = "/org/freedesktop/secrets";
const LOGIN: &str = "/org/freedesktop/secrets/collection/login";
const LIMIT: Duration = Duration::from_secs(15);

pub fn unlock() -> Result<()> {
  let uid = rustix::process::getuid().as_raw();
  let bus = Connection::new_address(&format!("unix:path=/run/user/{uid}/bus"))?;
  unlock_on(&bus, || {
    rpassword::prompt_password("Desktop keyring password: ")
      .context("terminal required, use ssh -t HOST unlock-keyring")
  })?;
  println!("Desktop login keyring verified unlocked.");
  Ok(())
}

fn unlock_on(bus: &Connection, prompt: impl FnOnce() -> Result<String>) -> Result<()> {
  // Bind all calls to the existing owner, including after prompting.
  let (owner,): (String,) = bus
    .with_proxy("org.freedesktop.DBus", "/org/freedesktop/DBus", LIMIT)
    .method_call(
      "org.freedesktop.DBus",
      "GetNameOwner",
      ("org.freedesktop.secrets",),
    )?;
  let service = bus.with_proxy(owner.as_str(), SERVICE, LIMIT);
  let login = bus.with_proxy(owner.as_str(), LOGIN, LIMIT);
  let locked = || login.get::<bool>("org.freedesktop.Secret.Collection", "Locked");
  if !locked()? {
    return Ok(());
  }
  let password = Zeroizing::new(prompt()?);
  let (_, session): (Variant<String>, ObjectPath) = service.method_call(
    "org.freedesktop.Secret.Service",
    "OpenSession",
    ("plain", Variant("")),
  )?;
  let secret = (
    &session,
    &[] as &[u8],
    password.as_bytes(),
    "text/plain; charset=utf8",
  );
  let result: Result<(), dbus::Error> = service.method_call(
    "org.gnome.keyring.InternalUnsupportedGuiltRiddenInterface",
    "UnlockWithMasterPassword",
    (ObjectPath::new(LOGIN).unwrap(), secret),
  );
  let _: Result<(), dbus::Error> = bus.with_proxy(owner.as_str(), session, LIMIT).method_call(
    "org.freedesktop.Secret.Session",
    "Close",
    (),
  );
  result?;
  ensure!(!locked()?, "Login keyring is still locked");
  Ok(())
}

#[test]
fn isolated_login_keyring() -> Result<()> {
  use std::{
    io::{BufRead, BufReader},
    process::{Child, Stdio},
    time::Instant,
  };
  if env::var_os("TEST_KEYRING").is_none() {
    return Ok(());
  }
  struct Guard(Child);
  impl Drop for Guard {
    fn drop(&mut self) {
      let _ = self.0.kill();
      let _ = self.0.wait();
    }
  }
  let temp = tempfile::tempdir()?;
  let dir = temp.path();
  let control = dir.join("run/keyring");
  fs::create_dir_all(&control)?;
  use std::os::unix::fs::PermissionsExt;
  fs::set_permissions(&control, fs::Permissions::from_mode(0o700))?;
  fs::create_dir_all(dir.join("data/keyrings"))?;
  let config = dir.join("session.conf");
  fs::write(
    &config,
    format!(
      r#"<busconfig><type>session</type><listen>unix:tmpdir={}</listen><auth>EXTERNAL</auth>
    <policy context="default"><allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/></policy></busconfig>"#,
      dir.display()
    ),
  )?;
  let mut broker = Guard(
    Command::new("dbus-daemon")
      .arg(format!("--config-file={}", config.display()))
      .args(["--print-address=1", "--nofork"])
      .stdout(Stdio::piped())
      .spawn()?,
  );
  let address = BufReader::new(broker.0.stdout.take().unwrap())
    .lines()
    .next()
    .context("D-Bus did not start")??;
  let daemon = || {
    let mut cmd = Command::new("gnome-keyring-daemon");
    cmd
      .env_clear()
      .env("PATH", env::var_os("PATH").unwrap())
      .env("HOME", dir)
      .env("XDG_RUNTIME_DIR", dir.join("run"))
      .env("XDG_DATA_HOME", dir.join("data"))
      .env("DBUS_SESSION_BUS_ADDRESS", &address)
      .arg(format!("--control-directory={}", control.display()))
      .stdout(Stdio::null());
    cmd
  };
  let mut login = Guard(
    daemon()
      .args(["--foreground", "--login"])
      .stdin(Stdio::piped())
      .spawn()?,
  );
  login.0.stdin.take().unwrap().write_all(b"fixture")?;
  let start = Instant::now();
  while !control.join("control").exists() {
    ensure!(start.elapsed() < Duration::from_secs(5), "keyring timeout");
    std::thread::sleep(Duration::from_millis(20));
  }
  ensure!(
    daemon()
      .args(["--start", "--components=secrets"])
      .status()?
      .success(),
    "keyring startup failed"
  );
  let bus = Connection::new_address(&address)?;
  let service = bus.with_proxy("org.freedesktop.secrets", SERVICE, LIMIT);
  let _: (Vec<ObjectPath>, ObjectPath) = service.method_call(
    "org.freedesktop.Secret.Service",
    "Lock",
    (vec![ObjectPath::new(LOGIN).unwrap()],),
  )?;
  assert!(unlock_on(&bus, || Ok("wrong".into())).is_err());
  fs::rename(control.join("control"), control.join("original"))?;
  let _decoy = std::os::unix::net::UnixListener::bind(control.join("control"))?;
  unlock_on(&bus, || Ok("fixture".into()))?;
  unlock_on(&bus, || panic!("prompted when already unlocked"))?;
  Ok(())
}
