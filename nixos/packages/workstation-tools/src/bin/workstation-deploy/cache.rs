use super::{generations, graph::system_file, output, store_name};
use anyhow::{Context, Result, ensure};
use rayon::prelude::*;
use reqwest::{Method, StatusCode, Url, blocking::Client};
use serde::Deserialize;
use std::{
  collections::{BTreeMap, BTreeSet},
  env, fs,
  io::{Read, Write},
  path::{Path, PathBuf},
  process::{Command, Stdio},
  time::Duration,
};

pub const PRIVATE: &str = "https://nix-cache.jetersen.dev/workstations/";
const PUBLIC: &str = "https://cache.nixos.org/";
type Paths = BTreeSet<String>;
type Inventory = BTreeMap<String, Metadata>;

#[derive(Clone, Deserialize)]
struct Metadata {
  references: Paths,
  #[serde(rename = "narSize")]
  size: u64,
  #[serde(default)]
  signatures: Vec<String>,
}

#[derive(clap::Args)]
pub struct Options {
  #[arg(long)]
  netrc: PathBuf,
  #[arg(long, default_value_t = 512)]
  max_mib: u32,
}

struct Caches {
  client: Client,
  private: Url,
  public: Url,
  login: String,
  password: String,
}

impl Caches {
  fn open(file: &Path) -> Result<Self> {
    rayon::ThreadPoolBuilder::new()
      .num_threads(if env::var_os("GITHUB_RUN_ID").is_some() {
        32
      } else {
        16
      })
      .build_global()?;
    let private = Url::parse(PRIVATE)?;
    let netrc = netrc::Netrc::parse(fs::read(file)?.as_slice())
      .ok()
      .context("Invalid cache netrc")?;
    let (_, auth) = netrc
      .hosts
      .into_iter()
      .find(|(host, _)| Some(host.as_str()) == private.host_str())
      .context("Missing private cache credentials")?;
    let client = Client::builder()
      .https_only(true)
      .timeout(Duration::from_secs(15))
      .build()?;
    Ok(Self {
      client,
      private,
      public: Url::parse(PUBLIC)?,
      login: auth.login,
      password: auth.password.context("Missing cache password")?,
    })
  }

  fn prepare(&self, method: Method, url: &Url) -> Result<reqwest::blocking::RequestBuilder> {
    ensure!(
      url.scheme() == "https" && url.username().is_empty() && url.password().is_none(),
      "Expected credential-free HTTPS URL"
    );
    let request = self.client.request(method, url.clone());
    // reqwest also strips authorization on cross-origin redirects.
    Ok(if url.origin() == self.private.origin() {
      request.basic_auth(&self.login, Some(&self.password))
    } else {
      request
    })
  }

  fn request(&self, method: Method, url: &Url) -> Result<Option<Vec<u8>>> {
    for delay in [0, 1, 2] {
      std::thread::sleep(Duration::from_secs(delay));
      let request = self.prepare(method.clone(), url)?;
      let response = match request.send() {
        Err(_) if delay < 2 => continue,
        other => other.map_err(|e| e.without_url())?,
      };
      let status = response.status();
      if status == StatusCode::NOT_FOUND {
        return Ok(None);
      }
      if (status == StatusCode::TOO_MANY_REQUESTS || status.is_server_error()) && delay < 2 {
        continue;
      }
      let response = response.error_for_status().map_err(|e| e.without_url())?;
      ensure!(status.is_success(), "Cache returned {status}");
      let mut data = Vec::new();
      if method == Method::GET {
        response.take(1048577).read_to_end(&mut data)?;
        ensure!(data.len() <= 1048576, "Oversized narinfo");
      }
      return Ok(Some(data));
    }
    unreachable!()
  }

  fn probe(&self, base: &Url, path: &str) -> Result<Option<Paths>> {
    probe(base, path, |method, url| self.request(method, url))
  }

  fn available(&self, path: &str) -> Result<Paths> {
    match self.probe(&self.public, path) {
      Ok(Some(refs)) => return Ok(refs),
      Err(e) if e.is::<reqwest::Error>() || e.is::<std::io::Error>() => {
        eprintln!("Upstream unavailable: {e}")
      }
      Err(e) => return Err(e),
      _ => {}
    }
    self
      .probe(&self.private, path)?
      .with_context(|| format!("Missing cached binary: {path}"))
  }
}

fn probe(
  base: &Url,
  path: &str,
  mut request: impl FnMut(Method, &Url) -> Result<Option<Vec<u8>>>,
) -> Result<Option<Paths>> {
  let hash = &store_name(path)?[..32];
  let Some(data) = request(Method::GET, &base.join(&format!("{hash}.narinfo"))?)? else {
    return Ok(None);
  };
  let (nar, refs) = narinfo(path, std::str::from_utf8(&data)?, base)?;
  // HEAD also refreshes Attic retention without transferring the archive.
  Ok(request(Method::HEAD, &nar)?.map(|_| refs))
}

fn narinfo(path: &str, data: &str, base: &Url) -> Result<(Url, Paths)> {
  let mut fields = BTreeMap::new();
  for line in data.lines() {
    let (k, v) = line.split_once(':').context("Malformed narinfo")?;
    ensure!(
      fields.insert(k, v.trim()).is_none() || k == "Sig",
      "Duplicate field {k}"
    );
  }
  ensure!(
    fields.get("StorePath") == Some(&path)
      && ["Sig", "NarHash", "URL"]
        .iter()
        .all(|k| fields.get(k).is_some_and(|v| !v.is_empty())),
    "Invalid narinfo for {path}"
  );
  let refs = fields
    .get("References")
    .unwrap_or(&"")
    .split_whitespace()
    .map(|name| {
      let path = format!("/nix/store/{name}");
      store_name(&path)?;
      Ok(path)
    })
    .collect::<Result<_>>()?;
  let url = base.join(fields["URL"])?;
  ensure!(url.scheme() == "https", "Insecure NAR URL");
  Ok((url, refs))
}

fn inventory(roots: &[String]) -> Result<Inventory> {
  for root in roots {
    store_name(root)?;
  }
  let paths: Inventory = serde_json::from_slice(&output(
    Command::new("nix")
      .args(["path-info", "--recursive", "--json", "--json-format", "1"])
      .args(roots),
  )?)?;
  ensure!(
    !roots.is_empty() && roots.iter().all(|path| paths.contains_key(path)),
    "Incomplete inventory"
  );
  Ok(paths)
}

fn walk(mut pending: Paths, lookup: impl Fn(&str) -> Result<Paths> + Sync) -> Result<usize> {
  let mut seen = Paths::new();
  while !pending.is_empty() {
    let refs = pending
      .par_iter()
      .map(|path| lookup(path))
      .collect::<Result<Vec<_>>>()?;
    seen.append(&mut pending);
    pending = refs
      .into_iter()
      .flatten()
      .filter(|r| !seen.contains(r))
      .collect();
  }
  println!("Verified {} cached paths.", seen.len());
  Ok(seen.len())
}

pub fn verify(netrc: &Path, paths: Vec<String>) -> Result<()> {
  let caches = Caches::open(netrc)?;
  walk(paths.into_iter().collect(), |p| caches.available(p))?;
  Ok(())
}

pub const EVIDENCE: &str = "cache-probes.json";
type Probes = BTreeMap<String, Paths>;

#[derive(serde::Serialize, Deserialize)]
struct Evidence {
  run: String,
  revision: String,
  started: std::time::SystemTime,
  probes: Probes,
}

// Previous roots predict work only. Every positive result must come from a fresh
// narinfo and NAR request in this job. A cold runner simply has no predictions.
pub fn prefetch(file: &Path, roots: &Path, dir: &Path, hosts: &[String]) -> Result<()> {
  let previous: Vec<_> = hosts
    .iter()
    .filter_map(|host| fs::canonicalize(roots.join(format!("ci-{host}"))).ok())
    .map(|p| p.to_string_lossy().into_owned())
    .collect();
  if previous.is_empty() {
    return Ok(());
  }
  let started = std::time::SystemTime::now();
  let paths = inventory(&previous)?;
  let caches = Caches::open(file)?;
  let probes: Probes = paths
    .par_iter()
    .filter_map(|(path, _)| {
      // Removed or expired paths need no recovery unless the new systems use them.
      caches.available(path).ok().map(|refs| (path.clone(), refs))
    })
    .collect();
  println!(
    "Preverified {}/{} previous paths in {:.2?}",
    probes.len(),
    paths.len(),
    started.elapsed()?
  );
  let evidence = Evidence {
    run: env::var("GITHUB_RUN_ID")?,
    revision: env::var("GITHUB_SHA")?,
    started,
    probes,
  };
  fs::write(dir.join(EVIDENCE), serde_json::to_vec(&evidence)?)?;
  Ok(())
}

fn fresh(dir: &Path, run: &str, revision: &str) -> Result<Probes> {
  let path = dir.join(EVIDENCE);
  if !path.try_exists()? {
    return Ok(Probes::new());
  }
  let data = fs::read(&path)?;
  fs::remove_file(path)?;
  let prior: Evidence = serde_json::from_slice(&data)?;
  if prior.run != run
    || prior.revision != revision
    || !prior
      .started
      .elapsed()
      .is_ok_and(|age| age < Duration::from_secs(3600))
  {
    return Ok(Probes::new());
  }
  Ok(prior.probes)
}

fn check_closure(required: &Inventory) -> Result<()> {
  for (path, info) in required {
    ensure!(
      info.references.iter().all(|r| required.contains_key(r)),
      "Incomplete local closure at {path}"
    );
  }
  Ok(())
}

fn upload_needed(
  metadata: &Metadata,
  required: bool,
  limit: u64,
  cached: Option<&Paths>,
) -> Result<bool> {
  if let Some(refs) = cached {
    ensure!(&metadata.references == refs, "Cache references differ");
    return Ok(false);
  }
  Ok(required || metadata.size < limit)
}

impl Options {
  pub fn publish(&self) -> Result<()> {
    let hosts = super::hosts()?;
    let dir = PathBuf::from(env::var("RUNNER_TEMP")?);
    let mut roots: Vec<String> =
      serde_json::from_slice(&fs::read(dir.join("evaluation-sources.json"))?)?;
    ensure!(!roots.is_empty(), "Missing evaluation sources");
    for host in &hosts {
      roots.push(
        fs::read_to_string(dir.join(system_file(host)))?
          .trim()
          .to_owned(),
      );
    }
    let required = inventory(&roots)?;
    check_closure(&required)?;
    self.upload(&required, &required, &dir)?;
    for host in &hosts {
      let target = fs::read_to_string(dir.join(system_file(host)))?;
      println!(
        "deployment-v1 {} {host} {}",
        env::var("GITHUB_SHA")?,
        target.trim()
      );
    }
    Ok(())
  }

  pub fn extras(&self) -> Result<()> {
    let dir = PathBuf::from(env::var("RUNNER_TEMP")?);
    let root = fs::canonicalize(dir.join("ci-extras"))?;
    let all = inventory(&[root.to_string_lossy().into_owned()])?;
    self.upload(&all, &Inventory::new(), &dir)
  }

  fn upload(&self, all: &Inventory, required: &Inventory, dir: &Path) -> Result<()> {
    let caches = Caches::open(&self.netrc)?;
    let limit = u64::from(self.max_mib) << 20;
    let prior = fresh(
      dir,
      &env::var("GITHUB_RUN_ID").unwrap_or_default(),
      &env::var("GITHUB_SHA").unwrap_or_default(),
    )?;
    let start = std::time::Instant::now();
    let selected = all
      .par_iter()
      .map(|(path, info)| {
        let probe;
        let cached = match prior.get(path) {
          Some(refs) => Some(refs),
          None => {
            probe = caches.probe(&caches.public, path)?;
            probe.as_ref()
          }
        };
        Ok(upload_needed(info, required.contains_key(path), limit, cached)?.then_some(path))
      })
      .collect::<Result<Vec<_>>>()?;
    let mut selected = selected.into_iter().flatten().collect::<Vec<_>>();
    // Start the biggest archives first to avoid a single large upload at the end.
    selected.sort_unstable_by_key(|path| std::cmp::Reverse(all[*path].size));
    let bytes: u64 = selected.iter().map(|path| all[*path].size).sum();
    println!("Candidate NAR size: {} MiB", bytes >> 20);
    let reused = all.keys().filter(|p| prior.contains_key(*p)).count();
    println!(
      "Checked {} paths in {:.2?}, reused {reused} probes, {} Attic candidates",
      all.len(),
      start.elapsed(),
      selected.len()
    );
    let start = std::time::Instant::now();
    if !selected.is_empty() {
      let mut child = Command::new("attic")
        .args([
          "push",
          "--jobs",
          "8",
          "--no-closure",
          "--stdin",
          "--ignore-upstream-cache-filter",
          "homelab:workstations",
        ])
        .stdin(Stdio::piped())
        .spawn()?;
      let mut input = child.stdin.take().context("Attic stdin")?;
      let written = selected
        .iter()
        .try_for_each(|path| writeln!(input, "{path}"));
      drop(input);
      ensure!(child.wait()?.success(), "Attic upload failed");
      written?;
    }
    println!("Attic push took {:.2?}", start.elapsed());
    // Nix provided the entire recursive inventory. Every edge is in the set and
    // every reference set must match, so independent probes need no depth barriers.
    let start = std::time::Instant::now();
    selected.par_iter().try_for_each(|path| -> Result<()> {
      if let Some(info) = required.get(*path) {
        let refs = caches
          .probe(&caches.private, path)?
          .with_context(|| format!("Missing uploaded binary: {path}"))?;
        ensure!(
          info.references == refs,
          "Attic references differ for {path}"
        );
      }
      Ok(())
    })?;
    println!(
      "Verified {} cached paths. Post-upload checks took {:.2?}",
      required.len(),
      start.elapsed()
    );
    Ok(())
  }

  pub fn refresh(&self) -> Result<()> {
    let caches = Caches::open(&self.netrc)?;
    let paths = inventory(&generations::installed()?)?;
    let count = paths
      .par_iter()
      .map(|(path, info)| -> Result<usize> {
        if info
          .signatures
          .iter()
          .any(|sig| sig.starts_with("cache.nixos.org-1:"))
        {
          return Ok(0);
        }
        if info.size >= u64::from(self.max_mib) << 20
          && caches.probe(&caches.public, path)?.is_some()
        {
          return Ok(0);
        }
        Ok(usize::from(caches.probe(&caches.private, path)?.is_some()))
      })
      .sum::<Result<usize>>()?;
    println!("Refreshed {count} private paths.");
    Ok(())
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn metadata_without_an_archive_is_a_miss() -> Result<()> {
    let base = Url::parse(PRIVATE)?;
    let path = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-fixture";
    let cache = Caches {
      client: Client::new(),
      private: base.clone(),
      public: Url::parse(PUBLIC)?,
      login: "user".into(),
      password: "fixture".into(),
    };
    let mut calls = Vec::new();
    let result = probe(&base, path, |method, url| {
      let req = cache.prepare(method.clone(), url)?.build()?;
      calls.push((method.clone(), req.headers().contains_key("authorization")));
      Ok((method == Method::GET).then(|| {
        format!("StorePath: {path}\nNarHash: hash\nSig: signed\nURL: https://elsewhere.test/nar\n")
          .into_bytes()
      }))
    })?;
    assert_eq!(calls, [(Method::GET, true), (Method::HEAD, false)]);
    assert!(result.is_none());
    Ok(())
  }

  #[test]
  fn cycles_missing_dependencies_and_reference_drift() -> Result<()> {
    let roots = Paths::from(["a".into()]);
    let refs = Paths::from(["b".into()]);
    assert_eq!(walk(roots.clone(), |_| Ok(refs.clone()))?, 2);
    assert!(
      walk(roots.clone(), |path| {
        ensure!(path != "b", "missing");
        Ok(refs.clone())
      })
      .is_err()
    );
    let info = Metadata {
      references: refs,
      size: 513,
      signatures: Vec::new(),
    };
    assert!(upload_needed(&info, true, 512, None)?);
    assert!(!upload_needed(&info, false, 512, None)?);
    assert!(upload_needed(&info, true, 512, Some(&Paths::new())).is_err());
    assert!(!upload_needed(&info, true, 512, Some(&info.references))?);
    let mut inventory = Inventory::from([("a".into(), info)]);
    assert!(check_closure(&inventory).is_err());
    inventory.insert(
      "b".into(),
      Metadata {
        references: roots,
        size: 0,
        signatures: Vec::new(),
      },
    );
    check_closure(&inventory)
  }

  #[test]
  fn probes_are_single_use_and_scoped_to_a_recent_run() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let probes = Probes::from([("a".into(), Paths::new())]);
    for (run, revision, age) in [
      ("another", "rev", 0),
      ("job", "other", 0),
      ("job", "rev", 3601),
      ("job", "rev", 0),
    ] {
      let evidence = Evidence {
        run: run.into(),
        revision: revision.into(),
        started: std::time::SystemTime::now() - Duration::from_secs(age),
        probes: probes.clone(),
      };
      fs::write(dir.path().join(EVIDENCE), serde_json::to_vec(&evidence)?)?;
      let got = fresh(dir.path(), "job", "rev")?;
      if run == "job" && revision == "rev" && age == 0 {
        assert_eq!(got, probes);
      } else {
        assert!(got.is_empty());
      }
      assert!(fresh(dir.path(), "job", "rev")?.is_empty());
    }
    Ok(())
  }

  #[test]
  fn rejects_mismatched_metadata() -> Result<()> {
    let base = Url::parse(PRIVATE)?;
    let path = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-fixture";
    let data = format!("StorePath: {path}\nNarHash: hash\nSig: signed\nURL: nar/file\n");
    assert_eq!(narinfo(path, &data, &base)?.0, base.join("nar/file")?);
    for invalid in [
      data.replace("nar/file", "http://host/file"),
      data.replace("fixture", "other"),
      format!("{data}References: ../other"),
      format!("{data}URL: other"),
    ] {
      assert!(narinfo(path, &invalid, &base).is_err());
    }
    Ok(())
  }
}
