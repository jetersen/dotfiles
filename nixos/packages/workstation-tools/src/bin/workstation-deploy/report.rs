use super::{output, store_name};
use anyhow::{Context, Result, ensure};
use serde::Deserialize;
use std::{
  cmp::Reverse,
  collections::{BTreeMap, BTreeSet},
  env,
  fs::OpenOptions,
  io::Write,
  path::Path,
  process::Command,
};

const TOP_CHANGES: usize = 5;
const MAX_LOCAL_BUILDS_PRINTED: usize = 30;
const MIB: f64 = (1u64 << 20) as f64;
const GIB: f64 = (1u64 << 30) as f64;

#[derive(Default, Debug, PartialEq, Eq)]
pub struct DryRunPlan {
  pub local_builds: BTreeSet<String>,
  pub fetches: BTreeSet<String>,
  pub warnings: BTreeSet<String>,
}

impl DryRunPlan {
  pub fn merge(&mut self, other: Self) {
    self.local_builds.extend(other.local_builds);
    self.fetches.extend(other.fetches);
    self.warnings.extend(other.warnings);
  }
}

#[derive(Clone, Copy)]
enum Section {
  Built,
  Fetched,
}

pub fn parse_dry_run(stderr: &str) -> DryRunPlan {
  let mut plan = DryRunPlan::default();
  let mut section = None;

  for line in stderr.lines() {
    let trimmed = line.trim();
    if trimmed.is_empty() {
      section = None;
      continue;
    }

    let indented = line.starts_with(' ') || line.starts_with('\t');
    if !indented {
      if trimmed.ends_with(':') && trimmed.contains("will be built") {
        section = Some(Section::Built);
      } else if trimmed.ends_with(':') && trimmed.contains("will be fetched") {
        section = Some(Section::Fetched);
      } else {
        section = None;
        if trimmed.starts_with("warning:") || trimmed.starts_with("error:") {
          plan.warnings.insert(trimmed.to_owned());
        }
      }
      continue;
    }

    if let Some(kind) = section
      && let Some(token) = trimmed.split_whitespace().next()
      && token.starts_with("/nix/store/")
    {
      match kind {
        Section::Built => {
          plan.local_builds.insert(token.to_owned());
        }
        Section::Fetched => {
          plan.fetches.insert(token.to_owned());
        }
      }
    }
  }

  plan
}

fn short_name(store_path: &str) -> &str {
  store_name(store_path)
    .ok()
    .and_then(|name| name.get(33..))
    .unwrap_or(store_path)
}

pub fn print_build_plan(plan: &DryRunPlan) {
  for warning in &plan.warnings {
    eprintln!("{warning}");
  }
  eprintln!(
    "Build plan: {} local derivation(s), {} path(s) to fetch",
    plan.local_builds.len(),
    plan.fetches.len()
  );
  if plan.local_builds.is_empty() {
    return;
  }

  let mut names: Vec<_> = plan
    .local_builds
    .iter()
    .map(|path| short_name(path))
    .collect();
  names.sort_unstable();
  eprintln!("Local builds:");
  for name in names.iter().take(MAX_LOCAL_BUILDS_PRINTED) {
    eprintln!("  - {name}");
  }
  if names.len() > MAX_LOCAL_BUILDS_PRINTED {
    eprintln!("  ... and {} more", names.len() - MAX_LOCAL_BUILDS_PRINTED);
  }
}

#[derive(Deserialize)]
struct PathInfo {
  references: BTreeSet<String>,
  #[serde(rename = "narSize")]
  nar_size: u64,
}

type PathGraph = BTreeMap<String, PathInfo>;

#[derive(Debug, PartialEq, Eq)]
pub struct ClosureDelta {
  pub label: String,
  pub old_bytes: u64,
  pub new_bytes: u64,
  pub old_paths: usize,
  pub new_paths: usize,
  pub added: Vec<(String, u64)>,
  pub removed: Vec<(String, u64)>,
}

impl ClosureDelta {
  pub fn delta_bytes(&self) -> i128 {
    i128::from(self.new_bytes) - i128::from(self.old_bytes)
  }

  pub fn delta_paths(&self) -> isize {
    self.new_paths as isize - self.old_paths as isize
  }
}

fn collect_closure<'a>(graph: &'a PathGraph, root: &'a str) -> Result<BTreeMap<&'a str, u64>> {
  let mut visited = BTreeMap::new();
  let mut stack = vec![root];
  while let Some(path) = stack.pop() {
    if visited.contains_key(path) {
      continue;
    }
    let info = graph
      .get(path)
      .with_context(|| format!("Missing path-info for {path}"))?;
    visited.insert(path, info.nar_size);
    for reference in &info.references {
      if !visited.contains_key(reference.as_str()) {
        stack.push(reference.as_str());
      }
    }
  }
  Ok(visited)
}

fn compute_delta(
  label: &str,
  graph: &PathGraph,
  old_root: &str,
  new_root: &str,
) -> Result<ClosureDelta> {
  let old_closure = collect_closure(graph, old_root)?;
  let new_closure = collect_closure(graph, new_root)?;

  let old_bytes = old_closure.values().copied().sum();
  let new_bytes = new_closure.values().copied().sum();

  let mut added: Vec<(String, u64)> = new_closure
    .iter()
    .filter(|(path, _)| !old_closure.contains_key(*path))
    .map(|(path, size)| ((*path).to_owned(), *size))
    .collect();
  added.sort_unstable_by(|a, b| Reverse(a.1).cmp(&Reverse(b.1)).then_with(|| a.0.cmp(&b.0)));
  added.truncate(TOP_CHANGES);

  let mut removed: Vec<(String, u64)> = old_closure
    .iter()
    .filter(|(path, _)| !new_closure.contains_key(*path))
    .map(|(path, size)| ((*path).to_owned(), *size))
    .collect();
  removed.sort_unstable_by(|a, b| Reverse(a.1).cmp(&Reverse(b.1)).then_with(|| a.0.cmp(&b.0)));
  removed.truncate(TOP_CHANGES);

  Ok(ClosureDelta {
    label: label.to_owned(),
    old_bytes,
    new_bytes,
    old_paths: old_closure.len(),
    new_paths: new_closure.len(),
    added,
    removed,
  })
}

fn fetch_graph(roots: &[String]) -> Result<PathGraph> {
  for root in roots {
    store_name(root)?;
  }
  let bytes = output(
    Command::new("nix")
      .args(["path-info", "--recursive", "--json", "--json-format", "1"])
      .args(roots),
  )?;
  let graph: PathGraph = serde_json::from_slice(&bytes)?;
  ensure!(
    !roots.is_empty() && roots.iter().all(|root| graph.contains_key(root)),
    "Incomplete path-info response"
  );
  Ok(graph)
}

fn format_delta(delta: &ClosureDelta) -> String {
  let mut out = String::new();
  if delta.old_bytes == delta.new_bytes && delta.added.is_empty() && delta.removed.is_empty() {
    out.push_str(&format!(
      "Closure delta for {}: {:.2} GiB (unchanged, {} paths)\n",
      delta.label,
      delta.new_bytes as f64 / GIB,
      delta.new_paths
    ));
    return out;
  }

  let delta_mib = delta.delta_bytes() as f64 / MIB;
  out.push_str(&format!(
    "Closure delta for {}: {:.2} GiB -> {:.2} GiB ({:+.1} MiB, {:+} paths)\n",
    delta.label,
    delta.old_bytes as f64 / GIB,
    delta.new_bytes as f64 / GIB,
    delta_mib,
    delta.delta_paths()
  ));
  if !delta.added.is_empty() {
    out.push_str("  Top added:\n");
    for (path, size) in &delta.added {
      out.push_str(&format!(
        "    + {:6.1} MiB  {}\n",
        *size as f64 / MIB,
        short_name(path)
      ));
    }
  }
  if !delta.removed.is_empty() {
    out.push_str("  Top removed:\n");
    for (path, size) in &delta.removed {
      out.push_str(&format!(
        "    - {:6.1} MiB  {}\n",
        *size as f64 / MIB,
        short_name(path)
      ));
    }
  }
  out
}

fn write_step_summary(plan: Option<&DryRunPlan>, deltas: &[ClosureDelta]) {
  let Ok(path) = env::var("GITHUB_STEP_SUMMARY") else {
    return;
  };
  let Ok(mut file) = OpenOptions::new().create(true).append(true).open(path) else {
    return;
  };
  let _ = writeln!(file, "### Nix Build & Closure Report\n");
  if let Some(plan) = plan {
    let _ = writeln!(
      file,
      "- Local derivations built: **{}** (fetched paths: **{}**)",
      plan.local_builds.len(),
      plan.fetches.len()
    );
  }
  if !deltas.is_empty() {
    let _ = writeln!(file, "\n| Host | Before | After | Delta | Paths |");
    let _ = writeln!(file, "| --- | ---: | ---: | ---: | ---: |");
    for delta in deltas {
      let _ = writeln!(
        file,
        "| {} | {:.2} GiB | {:.2} GiB | {:+.1} MiB | {:+} |",
        delta.label,
        delta.old_bytes as f64 / GIB,
        delta.new_bytes as f64 / GIB,
        delta.delta_bytes() as f64 / MIB,
        delta.delta_paths()
      );
    }
  }
  let _ = writeln!(file);
}

pub fn print_deltas(pairs: &[(&str, String, String)], plan: Option<&DryRunPlan>) -> Result<()> {
  if pairs.is_empty() {
    write_step_summary(plan, &[]);
    return Ok(());
  }

  let mut unique_roots = BTreeSet::new();
  for (_, old_path, new_path) in pairs {
    unique_roots.insert(old_path.clone());
    unique_roots.insert(new_path.clone());
  }
  let roots: Vec<String> = unique_roots.into_iter().collect();
  let graph = match fetch_graph(&roots) {
    Ok(graph) => graph,
    Err(err) => {
      write_step_summary(plan, &[]);
      return Err(err);
    }
  };

  let mut deltas = Vec::with_capacity(pairs.len());
  for (label, old_path, new_path) in pairs {
    let delta = compute_delta(label, &graph, old_path, new_path)?;
    print!("{}", format_delta(&delta));
    deltas.push(delta);
  }
  write_step_summary(plan, &deltas);
  Ok(())
}

pub fn diff(old: &Path, new: &Path) -> Result<()> {
  let old_path = std::fs::canonicalize(old)
    .with_context(|| format!("Resolving {}", old.display()))?
    .to_string_lossy()
    .into_owned();
  let new_path = std::fs::canonicalize(new)
    .with_context(|| format!("Resolving {}", new.display()))?
    .to_string_lossy()
    .into_owned();
  print_deltas(&[("closure", old_path, new_path)], None)
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn parses_single_and_multi_dry_run_sections() {
    let stderr = "\
warning: Git tree '/tmp/repo' is dirty
these 2 derivations will be built:
  /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-foo-1.0.drv
  /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-bar-2.0.drv
this path will be fetched (1.23 MiB download, 4.56 MiB unpacked):
  /nix/store/cccccccccccccccccccccccccccccccc-baz-3.0
";
    let parsed = parse_dry_run(stderr);
    assert_eq!(
      parsed.local_builds,
      BTreeSet::from([
        "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-foo-1.0.drv".to_owned(),
        "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-bar-2.0.drv".to_owned(),
      ])
    );
    assert_eq!(
      parsed.fetches,
      BTreeSet::from(["/nix/store/cccccccccccccccccccccccccccccccc-baz-3.0".to_owned()])
    );
    assert_eq!(
      parsed.warnings,
      BTreeSet::from(["warning: Git tree '/tmp/repo' is dirty".to_owned()])
    );
  }

  #[test]
  fn computes_closure_delta_with_cycles_and_top_changes() -> Result<()> {
    let p = |tag: &str, name: &str| format!("/nix/store/{}{name}", tag.repeat(32));
    let old_root = p("a", "-system-old");
    let new_root = p("b", "-system-new");
    let shared = p("c", "-shared-lib");
    let dropped = p("d", "-dotnet-sdk-8.0.428");
    let added_small = p("e", "-small-tool");
    let added_big = p("f", "-tabularis-0.38.0");

    let graph = PathGraph::from([
      (
        old_root.clone(),
        PathInfo {
          references: BTreeSet::from([shared.clone(), dropped.clone()]),
          nar_size: 100,
        },
      ),
      (
        new_root.clone(),
        PathInfo {
          references: BTreeSet::from([shared.clone(), added_small.clone(), added_big.clone()]),
          nar_size: 120,
        },
      ),
      (
        shared.clone(),
        PathInfo {
          // Self-reference cycle must not loop forever.
          references: BTreeSet::from([shared.clone()]),
          nar_size: 500,
        },
      ),
      (
        dropped.clone(),
        PathInfo {
          references: BTreeSet::new(),
          nar_size: 10 * (1 << 20),
        },
      ),
      (
        added_small.clone(),
        PathInfo {
          references: BTreeSet::new(),
          nar_size: 1 << 20,
        },
      ),
      (
        added_big.clone(),
        PathInfo {
          references: BTreeSet::new(),
          nar_size: 4 * (1 << 20),
        },
      ),
    ]);

    let delta = compute_delta("rocket", &graph, &old_root, &new_root)?;
    assert_eq!(delta.old_paths, 3);
    assert_eq!(delta.new_paths, 4);
    assert_eq!(delta.delta_paths(), 1);
    assert_eq!(delta.added[0].0, added_big);
    assert_eq!(delta.added[1].0, added_small);
    assert_eq!(delta.removed[0].0, dropped);
    let rendered = format_delta(&delta);
    assert!(rendered.contains("tabularis-0.38.0"));
    assert!(rendered.contains("dotnet-sdk-8.0.428"));
    Ok(())
  }
}
