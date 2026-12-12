use super::{output, store_name};
use anyhow::{Context, Result, ensure};
use serde::Deserialize;
use std::{
  collections::{BTreeMap, BTreeSet},
  env, fs,
  os::unix::fs::symlink,
  path::{Path, PathBuf},
  process::Command,
};

pub const MANIFESTS: [&str; 5] = [
  "framework-system",
  "rocket-system",
  "check-outputs",
  "pc2mqtt-deps",
  "project-shells",
];

#[derive(Deserialize)]
struct Targets {
  checks: Vec<String>,
  shells: Vec<String>,
}

#[derive(Deserialize)]
struct Row {
  #[serde(rename = "drvPath")]
  drv: String,
  #[serde(deserialize_with = "unique_outputs")]
  outputs: BTreeMap<String, String>,
}

// serde's default map would silently overwrite a duplicate output.
fn unique_outputs<'de, D: serde::Deserializer<'de>>(
  d: D,
) -> Result<BTreeMap<String, String>, D::Error> {
  struct Outputs;
  impl<'de> serde::de::Visitor<'de> for Outputs {
    type Value = BTreeMap<String, String>;
    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
      f.write_str("unique outputs")
    }
    fn visit_map<A: serde::de::MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
      let mut outputs = BTreeMap::new();
      while let Some((k, v)) = map.next_entry()? {
        if outputs.insert(k, v).is_some() {
          return Err(serde::de::Error::custom("Duplicate output"));
        }
      }
      Ok(outputs)
    }
  }
  d.deserialize_map(Outputs)
}

fn selections<'a>(
  rows: impl Iterator<Item = &'a Row>,
  aliases: bool,
) -> Result<BTreeMap<String, &'a str>> {
  let mut selected = BTreeMap::new();
  for row in rows {
    ensure!(
      store_name(&row.drv)?.ends_with(".drv") && !row.outputs.is_empty(),
      "Invalid derivation selection"
    );
    for (name, path) in &row.outputs {
      store_name(path)?;
      ensure!(
        name.starts_with(|c: char| c.is_ascii_alphabetic() || c == '_')
          && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_+-".contains(&b)),
        "Invalid output name"
      );
      if let Some(old) = selected.insert(format!("{}^{name}", row.drv), path.as_str()) {
        ensure!(aliases && old == path, "Duplicate or mismatched output");
      }
    }
  }
  ensure!(!selected.is_empty(), "Empty graph");
  Ok(selected)
}

fn root(dir: &Path, name: &str, target: &str) -> Result<()> {
  let temp = dir.join(format!("{name}.tmp"));
  fs::remove_file(&temp).or_else(ignore_missing)?;
  symlink(target, &temp)?;
  fs::rename(temp, dir.join(name))?;
  Ok(())
}
fn ignore_missing(e: std::io::Error) -> std::io::Result<()> {
  if e.kind() == std::io::ErrorKind::NotFound {
    Ok(())
  } else {
    Err(e)
  }
}

fn plan(dir: &Path, host: &str, extras: &[String]) -> Result<Vec<Row>> {
  let cache = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .unwrap_or_else(|| std::env::home_dir().unwrap_or_default().join(".cache"));
  let bytes = output(
    Command::new("nix")
      .arg("build")
      .arg(format!(
        ".#nixosConfigurations.{host}.config.system.build.toplevel"
      ))
      .args(extras)
      .args(["--no-update-lock-file", "--no-link", "--dry-run", "--json"])
      .env("XDG_CACHE_HOME", cache.join(format!("eval-{host}"))),
  )?;
  fs::write(dir.join(format!("{host}-plan.json")), &bytes)?;
  let rows: Vec<Row> = serde_json::from_slice(&bytes)?;
  ensure!(
    rows.len() == extras.len() + 1
      && rows[0].drv.contains(&format!("-nixos-system-{host}-"))
      && rows[0].outputs.keys().eq(["out"]),
    "Unexpected {host} plan"
  );
  Ok(rows)
}

pub fn build() -> Result<()> {
  let dir = PathBuf::from(env::var("RUNNER_TEMP")?);
  let roots =
    PathBuf::from(env::var_os("CI_GCROOTS").unwrap_or_else(|| "/nix/var/nix/gcroots".into()));
  fs::create_dir_all(&roots)?;
  for name in MANIFESTS {
    fs::remove_file(dir.join(name)).or_else(ignore_missing)?;
  }
  let Targets { checks, shells } = serde_json::from_slice(&output(Command::new("nix").args([
    "eval",
    "--no-update-lock-file",
    "--json",
    ".#ci-tools.targets",
  ]))?)?;
  for (items, prefix) in [
    (&checks, ".#checks.x86_64-linux."),
    (&shells, ".#devShells.x86_64-linux."),
  ] {
    ensure!(
      !items.is_empty()
        && items.iter().collect::<BTreeSet<_>>().len() == items.len()
        && items
          .iter()
          .all(|item| item.starts_with(prefix) && item.len() > prefix.len()),
      "Invalid CI targets"
    );
  }
  let deps = checks.len() + 1;
  let extras: Vec<_> = checks
    .into_iter()
    .chain([".#pc2mqtt.cargoArtifacts".into()])
    .chain(shells)
    .chain([".#proton-ge^*".into()])
    .collect();
  // Both independent evaluators must finish before either error is returned.
  let (framework, rocket) = std::thread::scope(|s| {
    let peer = s.spawn(|| plan(&dir, "rocket", &[]));
    (
      plan(&dir, "framework", &extras),
      peer.join().expect("Rocket planner panicked"),
    )
  });
  let (framework, rocket) = (framework?, rocket?);
  let proton = framework.last().context("Missing Proton")?;
  ensure!(
    proton.outputs.keys().eq(["out", "steamcompattool"]),
    "Incomplete Proton selection"
  );
  let selected = selections(framework.iter().chain(&rocket), true)?;
  let drvs: BTreeSet<_> = framework
    .iter()
    .chain(&rocket)
    .map(|row| &row.drv)
    .collect();
  for (i, drv) in drvs.iter().enumerate() {
    root(&roots, &format!("ci-eval-{i}.drv"), drv)?;
  }
  let bytes = output(
    Command::new("nix")
      .arg("build")
      .args(selected.keys())
      .args([
        "--no-update-lock-file",
        "--keep-going",
        "--max-jobs",
        "1",
        "--cores",
        "4",
        "--out-link",
      ])
      .arg(roots.join("ci-build-graph"))
      .arg("--json"),
  )?;
  fs::write(dir.join("build-graph.json"), &bytes)?;
  let actual: Vec<Row> = serde_json::from_slice(&bytes)?;
  ensure!(
    selections(actual.iter(), false)? == selected,
    "Realization differs from plan"
  );
  for (name, link, rows) in [
    ("framework-system", "framework", &framework[..1]),
    ("rocket-system", "rocket", &rocket[..]),
    ("check-outputs", "checks", &framework[1..deps]),
    ("pc2mqtt-deps", "pc2mqtt-deps", &framework[deps..=deps]),
    (
      "project-shells",
      "project-shells",
      &framework[deps + 1..extras.len()],
    ),
    ("proton-ge", "proton-ge", std::slice::from_ref(proton)),
  ] {
    let mut paths = Vec::new();
    for path in rows.iter().flat_map(|row| row.outputs.values()) {
      if paths.contains(&path.as_str()) {
        continue;
      }
      let suffix = if paths.is_empty() {
        String::new()
      } else {
        format!("-{}", paths.len())
      };
      root(&roots, &format!("ci-{link}{suffix}"), path)?;
      paths.push(path.as_str());
    }
    if MANIFESTS.contains(&name) {
      fs::write(dir.join(name), format!("{}\n", paths.join("\n")))?;
    }
  }
  Ok(())
}
