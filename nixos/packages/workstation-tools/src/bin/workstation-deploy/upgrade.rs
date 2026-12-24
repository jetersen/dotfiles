use super::{output, store_name};
use anyhow::{Context, Result, ensure};
use reqwest::Url;
use std::{
  path::{Path, PathBuf},
  process::Command,
  time::{Duration, Instant},
};

#[derive(clap::Args)]
pub struct Options {
  #[arg(long)]
  flake: String,
  #[arg(long,value_parser=super::HOSTS)]
  host: String,
  #[arg(long)]
  rebuild: PathBuf,
  #[arg(long)]
  retry_failed_unit: Vec<String>,
}

fn pin(flake: &str, rev: &str) -> Result<Url> {
  ensure!(
    rev.len() == 40
      && rev
        .bytes()
        .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase()),
    "Expected immutable revision"
  );
  let mut url = Url::parse(flake)?;
  ensure!(
    url.scheme() == "git+https" && url.host().is_some() && url.fragment().is_none(),
    "Expected HTTPS Git flake"
  );
  let pairs: Vec<_> = url
    .query_pairs()
    .filter(|(k, _)| k != "rev")
    .map(|(k, v)| (k.into_owned(), v.into_owned()))
    .collect();
  url
    .query_pairs_mut()
    .clear()
    .extend_pairs(pairs)
    .append_pair("rev", rev);
  Ok(url)
}

impl Options {
  pub fn run(self) -> Result<()> {
    // Limit preparation only. Interrupting switch can leave a partially activated system.
    let start = Instant::now();
    let deadline = start + Duration::from_secs(900);
    let nix = |args: &[&str]| -> Result<String> {
      let seconds = deadline.saturating_duration_since(Instant::now()).as_secs();
      ensure!(seconds > 0, "Cache readiness deadline exceeded");
      Ok(
        String::from_utf8(output(
          Command::new("timeout")
            .arg(seconds.to_string())
            .arg("nix")
            .args(args),
        )?)?
        .trim()
        .to_owned(),
      )
    };
    let metadata: serde_json::Value = serde_json::from_str(&nix(&[
      "flake",
      "metadata",
      "--json",
      "--refresh",
      "--no-write-lock-file",
      &self.flake,
    ])?)?;
    let rev = metadata["locked"]["rev"]
      .as_str()
      .context("Missing locked revision")?;
    let flake = pin(&self.flake, rev)?;
    let current = Path::new("/run/current-system").canonicalize()?;
    if super::selection::matches(&current, rev, &self.host) {
      return self.already_running(Path::new("systemctl"));
    }
    let staging = tempfile::tempdir()?;
    match super::selection::stage(rev, &self.host, &staging.path().join("system"), nix) {
      Ok(target) => {
        println!("Verified CI system for {rev} in {:.2?}", start.elapsed());
        return self.switch(&target);
      }
      Err(error) => eprintln!("Using pinned flake evaluation: {error:#}"),
    }
    let installable = format!(
      "{flake}#nixosConfigurations.{}.config.system.build.toplevel",
      self.host
    );
    let target = nix(&["eval", "--raw", "--no-write-lock-file", &installable])?;
    store_name(&target)?;
    self.activate(&current, &target, &installable, nix, Path::new("systemctl"))
  }

  fn activate(
    self,
    current: &Path,
    target: &str,
    installable: &str,
    nix: impl Fn(&[&str]) -> Result<String>,
    ctl: &Path,
  ) -> Result<()> {
    if current == Path::new(target) {
      return self.already_running(ctl);
    }
    let staging = tempfile::tempdir()?;
    let root = staging.path().join("system");
    nix(&[
      "build",
      "--out-link",
      root.to_str().context("Invalid root")?,
      "--no-write-lock-file",
      installable,
    ])?;
    ensure!(
      root.canonicalize()? == Path::new(target),
      "Downloaded system differs from selection"
    );
    self.switch(target)
  }

  fn already_running(self, ctl: &Path) -> Result<()> {
    // Home Manager can fail after switch has selected the target.
    for unit in self.retry_failed_unit {
      if output(Command::new(ctl).args(["show", &unit, "--property=ActiveState", "--value"]))?
        .trim_ascii()
        == b"failed"
      {
        ensure!(
          Command::new(ctl).args(["start", &unit]).status()?.success(),
          "Failed to recover {unit}"
        );
      }
    }
    println!("Selected system is already running.");
    Ok(())
  }

  fn switch(self, target: &str) -> Result<()> {
    ensure!(
      Command::new(self.rebuild)
        .args(["switch", "--no-reexec", "--store-path", target])
        .status()?
        .success(),
      "Switch failed"
    );
    Ok(())
  }
}

#[test]
fn pins_only_one_full_revision() -> Result<()> {
  let rev = "a".repeat(40);
  assert_eq!(
    pin("git+https://host/r?rev=old&ref=main", &rev)?.as_str(),
    format!("git+https://host/r?ref=main&rev={rev}")
  );
  assert!(pin("git+https://host/r", "main").is_err());
  assert!(pin("git+https://host/r#x", &rev).is_err());
  Ok(())
}

#[test]
fn retry_only_failed_units_and_keep_download_root_until_switch() -> Result<()> {
  use std::{
    fs,
    os::unix::fs::{PermissionsExt, symlink},
  };
  let dir = tempfile::tempdir()?;
  let dir = dir.path();
  let runner = dir.join("runner");
  let calls = dir.join("calls");
  let target = dir.to_str().unwrap();
  let options = || Options {
    host: "rocket".into(),
    flake: String::new(),
    retry_failed_unit: vec!["healthy".into(), "broken".into()],
    rebuild: runner.clone(),
  };
  let script = |body: &str| -> Result<()> {
    let bash = std::env::split_paths(&std::env::var_os("PATH").unwrap())
      .map(|p| p.join("bash"))
      .find(|p| p.exists())
      .unwrap();
    fs::write(
      &runner,
      format!("#!{}\nset -eu\ncd '{}'\n{body}\n", bash.display(), target),
    )?;
    fs::set_permissions(&runner, fs::Permissions::from_mode(0o700))?;
    Ok(())
  };
  script(
    r#"case "$1 $2" in
    "show healthy") echo active ;;
    "show broken") echo failed ;;
    "start broken") echo "$2" > calls ;;
    *) exit 1 ;;
  esac"#,
  )?;
  options().activate(dir, target, "", |_| panic!("unnecessary download"), &runner)?;
  assert_eq!(fs::read_to_string(&calls)?, "broken\n");
  fs::remove_file(&calls)?;
  script("if [ \"$1\" = show ]; then echo failed; else exit 1; fi")?;
  assert!(
    options()
      .activate(dir, target, "", |_| unreachable!(), &runner)
      .is_err()
  );
  script(
    r#"test "$*" = "switch --no-reexec --store-path $PWD"
    test "$(readlink "$(cat root)")" = "$PWD"
    touch calls"#,
  )?;
  let current = dir.join("other");
  fs::create_dir(&current)?;
  for actual in [None, Some(current.as_path()), Some(dir)] {
    let result = options().activate(
      &current,
      target,
      "pinned",
      |args| {
        ensure!(args.last() == Some(&"pinned"), "Unpinned");
        let actual = actual.context("Simulated substitution failure")?;
        symlink(actual, args[2])?;
        fs::write(dir.join("root"), args[2])?;
        Ok(String::new())
      },
      &runner,
    );
    assert_eq!(result.is_ok(), actual == Some(dir), "{result:?}");
    assert_eq!(calls.exists(), actual == Some(dir));
  }
  assert!(!Path::new(&fs::read_to_string(dir.join("root"))?).exists());
  Ok(())
}
