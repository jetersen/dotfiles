use super::*;
use serde::Serialize;
use std::{
  collections::BTreeSet,
  ffi::OsStr,
  net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, TcpStream},
  time::Instant,
};

const GO_CACHE_THRESHOLD_BYTES: u64 = 2 * (1 << 30);
const TRASH_THRESHOLD_BYTES: u64 = 256 * (1 << 20);
const PROBE_TIMEOUT: Duration = Duration::from_millis(200);

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Finding {
  pub category: &'static str,
  pub severity: &'static str,
  pub target: String,
  pub detail: String,
}

#[derive(Debug, Serialize)]
struct Report {
  clean: bool,
  elapsed_ms: u64,
  findings: Vec<Finding>,
}

fn check_systemd_units(user: Option<&str>, findings: &mut Vec<Finding>) {
  if let Some(user) = user {
    let unit = format!("home-manager-{user}.service");
    if let Ok(out) = Command::new("systemctl")
      .args(["is-failed", &unit])
      .output()
      && out.status.success()
      && String::from_utf8_lossy(&out.stdout).trim() == "failed"
    {
      findings.push(Finding {
        category: "systemd",
        severity: "error",
        target: unit,
        detail: "Home Manager activation service is failed".into(),
      });
    }
  }

  if let Ok(out) = Command::new("systemctl")
    .args([
      "--user",
      "list-units",
      "--state=failed",
      "--no-legend",
      "--plain",
    ])
    .output()
    && out.status.success()
  {
    for line in String::from_utf8_lossy(&out.stdout).lines() {
      if let Some(unit) = line.split_whitespace().next() {
        findings.push(Finding {
          category: "systemd",
          severity: "error",
          target: unit.to_owned(),
          detail: "user systemd unit is failed".into(),
        });
      }
    }
  }
}

fn scan_systemd_user_dir(dir: &Path, findings: &mut Vec<Finding>) {
  let Ok(entries) = fs::read_dir(dir) else {
    return;
  };
  let mut paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
  paths.sort();

  for path in paths {
    let Ok(meta) = fs::symlink_metadata(&path) else {
      continue;
    };
    let ft = meta.file_type();
    if ft.is_dir() {
      scan_systemd_user_dir(&path, findings);
    } else if ft.is_symlink() {
      match fs::read_link(&path) {
        Ok(target) => {
          let target_str = target.to_string_lossy();
          if !target_str.starts_with("/nix/store/") && target_str != "/dev/null" {
            findings.push(Finding {
              category: "systemd-user",
              severity: "warn",
              target: path.display().to_string(),
              detail: format!("non-Nix symlink -> {target_str}"),
            });
          }
        }
        Err(err) => {
          findings.push(Finding {
            category: "systemd-user",
            severity: "warn",
            target: path.display().to_string(),
            detail: format!("unreadable symlink ({err})"),
          });
        }
      }
    } else {
      findings.push(Finding {
        category: "systemd-user",
        severity: "warn",
        target: path.display().to_string(),
        detail: "unmanaged regular file in ~/.config/systemd/user".into(),
      });
    }
  }
}

fn parse_local_proxy_addrs(proxy: &str) -> Vec<SocketAddr> {
  let Some(rest) = proxy
    .strip_prefix("http://")
    .or_else(|| proxy.strip_prefix("https://"))
    .or_else(|| proxy.strip_prefix("https+insecure://"))
  else {
    return Vec::new();
  };
  let Some(authority) = rest.split('/').next() else {
    return Vec::new();
  };
  if let Some(port_str) = authority.strip_prefix("127.0.0.1:") {
    return port_str
      .parse::<u16>()
      .ok()
      .map(|port| vec![SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), port)])
      .unwrap_or_default();
  }
  if let Some(port_str) = authority.strip_prefix("[::1]:") {
    return port_str
      .parse::<u16>()
      .ok()
      .map(|port| vec![SocketAddr::new(IpAddr::V6(Ipv6Addr::LOCALHOST), port)])
      .unwrap_or_default();
  }
  if let Some(port_str) = authority.strip_prefix("localhost:") {
    return port_str
      .parse::<u16>()
      .ok()
      .map(|port| {
        vec![
          SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), port),
          SocketAddr::new(IpAddr::V6(Ipv6Addr::LOCALHOST), port),
        ]
      })
      .unwrap_or_default();
  }
  Vec::new()
}

fn inspect_web_handlers(
  web: &serde_json::Map<String, Value>,
  probe: &impl Fn(SocketAddr) -> bool,
  findings: &mut Vec<Finding>,
) {
  for (host_port, config) in web {
    let Some(handlers) = config.get("Handlers").and_then(Value::as_object) else {
      continue;
    };
    for (mount, handler) in handlers {
      let Some(proxy) = handler.get("Proxy").and_then(Value::as_str) else {
        continue;
      };
      let addrs = parse_local_proxy_addrs(proxy);
      if !addrs.is_empty() && !addrs.into_iter().any(probe) {
        findings.push(Finding {
          category: "tailscale-serve",
          severity: "warn",
          target: format!("{host_port}{mount}"),
          detail: format!("proxy {proxy} is not listening"),
        });
      }
    }
  }
}

fn inspect_tailscale_serve_json(
  raw: &[u8],
  probe: impl Fn(SocketAddr) -> bool,
  findings: &mut Vec<Finding>,
) {
  let Ok(value) = serde_json::from_slice::<Value>(raw) else {
    return;
  };
  if let Some(web) = value.get("Web").and_then(Value::as_object) {
    inspect_web_handlers(web, &probe, findings);
  }
  if let Some(foreground) = value.get("Foreground").and_then(Value::as_object) {
    for session in foreground.values() {
      if let Some(web) = session.get("Web").and_then(Value::as_object) {
        inspect_web_handlers(web, &probe, findings);
      }
    }
  }
}

fn check_tailscale_serve(findings: &mut Vec<Finding>) {
  let Ok(out) = Command::new("tailscale")
    .args(["serve", "status", "--json"])
    .output()
  else {
    return;
  };
  if !out.status.success() || out.stdout.is_empty() {
    return;
  }
  inspect_tailscale_serve_json(
    &out.stdout,
    |addr| TcpStream::connect_timeout(&addr, PROBE_TIMEOUT).is_ok(),
    findings,
  );
}

fn dir_size_bytes(root: &Path) -> u64 {
  let Ok(entries) = fs::read_dir(root) else {
    return 0;
  };
  let mut total = 0u64;
  // Follow a symlinked root directory once via read_dir above, then use
  // symlink_metadata on all descendants so nested symlinks are never followed.
  let mut stack: Vec<PathBuf> = entries.flatten().map(|entry| entry.path()).collect();
  while let Some(path) = stack.pop() {
    let Ok(meta) = fs::symlink_metadata(&path) else {
      continue;
    };
    if meta.file_type().is_dir() {
      if let Ok(children) = fs::read_dir(&path) {
        for entry in children.flatten() {
          stack.push(entry.path());
        }
      }
    } else if meta.file_type().is_file() {
      total = total.saturating_add(meta.len());
    }
  }
  total
}

fn format_bytes(bytes: u64) -> String {
  const GIB: f64 = (1u64 << 30) as f64;
  const MIB: f64 = (1u64 << 20) as f64;
  if bytes >= (1u64 << 30) {
    format!("{:.2} GiB", bytes as f64 / GIB)
  } else {
    format!("{:.1} MiB", bytes as f64 / MIB)
  }
}

fn go_cache_dirs(home: &Path, env_val: Option<&OsStr>) -> Vec<PathBuf> {
  let default_dir = home.join(".cache/go-build");
  let mut dirs = Vec::new();
  let mut seen = BTreeSet::new();

  let mut push_unique = |path: PathBuf| {
    let key = fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
    if seen.insert(key) {
      dirs.push(path);
    }
  };

  if let Some(raw) = env_val
    && !raw.is_empty()
    && raw != OsStr::new("off")
  {
    let candidate = PathBuf::from(raw);
    if candidate.is_absolute() {
      push_unique(candidate);
    }
  }
  push_unique(default_dir);
  dirs
}

fn check_caches(
  home: &Path,
  go_cache_env: Option<&OsStr>,
  go_limit: u64,
  trash_limit: u64,
  findings: &mut Vec<Finding>,
) {
  for go_cache in go_cache_dirs(home, go_cache_env) {
    if go_cache.is_dir() {
      let size = dir_size_bytes(&go_cache);
      if size > go_limit {
        findings.push(Finding {
          category: "cache",
          severity: "warn",
          target: go_cache.display().to_string(),
          detail: format!(
            "{} exceeds {} threshold",
            format_bytes(size),
            format_bytes(go_limit)
          ),
        });
      }
    }
  }

  let trash = home.join(".local/share/Trash");
  if trash.is_dir() {
    let size = dir_size_bytes(&trash);
    if size > trash_limit {
      findings.push(Finding {
        category: "cache",
        severity: "warn",
        target: trash.display().to_string(),
        detail: format!(
          "{} exceeds {} threshold",
          format_bytes(size),
          format_bytes(trash_limit)
        ),
      });
    }
  }

  let test_cache = home.join(".cache/dotfiles-tests");
  if test_cache.is_dir()
    && fs::read_dir(&test_cache)
      .ok()
      .is_some_and(|mut it| it.next().is_some())
  {
    let size = dir_size_bytes(&test_cache);
    findings.push(Finding {
      category: "cache",
      severity: "warn",
      target: test_cache.display().to_string(),
      detail: format!("leftover dotfiles test directory ({})", format_bytes(size)),
    });
  }
}

fn check_gcroots(
  home: &Path,
  auto_dir: &Path,
  per_user_dir: Option<&Path>,
  findings: &mut Vec<Finding>,
) {
  if let Ok(entries) = fs::read_dir(auto_dir) {
    let mut paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    paths.sort();
    for root in paths {
      let Ok(target) = fs::read_link(&root) else {
        continue;
      };
      let Ok(rel) = target.strip_prefix(home) else {
        continue;
      };
      // Dangling /nix/var/nix/gcroots/auto entries no longer pin store paths
      // and are reaped automatically on the next nix-collect-garbage run.
      if !target.exists() {
        continue;
      }
      let rel_str = rel.to_string_lossy();
      if rel_str == ".local/state/home-manager/gcroots/current-home"
        || rel_str.starts_with(".local/state/nix/profiles/")
        || rel_str == ".cache/nix/flake-registry.json"
      {
        continue;
      }
      if rel_str.starts_with(".cache/")
        || rel_str.starts_with(".t3/")
        || rel_str.starts_with(".local/state/t3-completion-notifier/")
        || rel_str.starts_with("worktrees/")
      {
        findings.push(Finding {
          category: "gcroot",
          severity: "warn",
          target: target.display().to_string(),
          detail: "scratch/cache GC root pinning Nix store paths".into(),
        });
      }
    }
  }

  if let Some(dir) = per_user_dir
    && let Ok(entries) = fs::read_dir(dir)
  {
    let mut paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    paths.sort();
    for root in paths {
      if fs::symlink_metadata(&root).is_ok_and(|m| m.file_type().is_symlink()) && !root.exists() {
        findings.push(Finding {
          category: "gcroot",
          severity: "warn",
          target: root.display().to_string(),
          detail: "broken per-user GC root".into(),
        });
      }
    }
  }
}

pub fn run(json_output: bool, check: bool) -> Result<()> {
  let started = Instant::now();
  let home_dir = home()?;
  let user = env::var("USER").ok();
  let mut findings = Vec::new();

  check_systemd_units(user.as_deref(), &mut findings);
  scan_systemd_user_dir(&home_dir.join(".config/systemd/user"), &mut findings);
  check_tailscale_serve(&mut findings);
  let go_cache_env = env::var_os("GOCACHE");
  check_caches(
    &home_dir,
    go_cache_env.as_deref(),
    GO_CACHE_THRESHOLD_BYTES,
    TRASH_THRESHOLD_BYTES,
    &mut findings,
  );
  let per_user = user
    .as_deref()
    .map(|u| PathBuf::from(format!("/nix/var/nix/gcroots/per-user/{u}")));
  check_gcroots(
    &home_dir,
    Path::new("/nix/var/nix/gcroots/auto"),
    per_user.as_deref(),
    &mut findings,
  );

  let report = Report {
    clean: findings.is_empty(),
    elapsed_ms: started.elapsed().as_millis() as u64,
    findings,
  };

  if json_output {
    println!("{}", serde_json::to_string_pretty(&report)?);
  } else if report.clean {
    println!("All hygiene checks clean ({} ms).", report.elapsed_ms);
  } else {
    println!(
      "Found {} hygiene issue(s) ({} ms):",
      report.findings.len(),
      report.elapsed_ms
    );
    for finding in &report.findings {
      println!(
        "  [{}] {}: {} ({})",
        finding.category, finding.severity, finding.target, finding.detail
      );
    }
  }

  ensure!(
    !check || report.clean,
    "Host hygiene found {} issue(s)",
    report.findings.len()
  );
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::{net::TcpListener, os::unix::fs::symlink};

  #[test]
  fn detects_unmanaged_systemd_user_entries_only() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let wants = dir.path().join("default.target.wants");
    fs::create_dir_all(&wants)?;

    // Managed Nix symlink and masked unit must be ignored.
    symlink(
      "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-home-manager-files/.config/systemd/user/t3code.service",
      dir.path().join("t3code.service"),
    )?;
    symlink("/dev/null", dir.path().join("masked.service"))?;

    // Unmanaged regular file and non-Nix symlink must be flagged.
    fs::write(dir.path().join("gortex.service"), "[Unit]\n")?;
    symlink(
      dir.path().join("t3code.service"),
      wants.join("t3code.service.before-resolved-rollout"),
    )?;

    let mut findings = Vec::new();
    scan_systemd_user_dir(dir.path(), &mut findings);
    assert_eq!(findings.len(), 2);
    assert!(
      findings.iter().any(
        |f| f.target.ends_with("gortex.service") && f.detail.contains("unmanaged regular file")
      )
    );
    assert!(findings.iter().any(|f| {
      f.target.ends_with("t3code.service.before-resolved-rollout")
        && f.detail.contains("non-Nix symlink")
    }));
    Ok(())
  }

  #[test]
  fn detects_dead_local_tailscale_serve_routes() -> Result<()> {
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let live_port = listener.local_addr()?.port();
    let v6_listener = TcpListener::bind("[::1]:0")?;
    let v6_port = v6_listener.local_addr()?.port();
    let dead_listener = TcpListener::bind("127.0.0.1:0")?;
    let dead_port = dead_listener.local_addr()?.port();
    drop(dead_listener);

    let payload = json!({
      "Web": {
        "rocket.ts.net:443": {
          "Handlers": {
            "/": { "Proxy": format!("http://127.0.0.1:{live_port}") },
            "/v6": { "Proxy": format!("http://localhost:{v6_port}") },
            "/sessions": { "Proxy": format!("http://127.0.0.1:{dead_port}/sessions") },
            "/tls": { "Proxy": format!("https+insecure://127.0.0.1:{dead_port}") },
            "/remote": { "Proxy": "https://example.com" }
          }
        }
      },
      "Foreground": {
        "sess1": {
          "Web": {
            "framework.ts.net:443": {
              "Handlers": {
                "/": { "Proxy": format!("http://127.0.0.1:{dead_port}") }
              }
            }
          }
        }
      }
    });

    let mut findings = Vec::new();
    inspect_tailscale_serve_json(
      payload.to_string().as_bytes(),
      |addr| TcpStream::connect_timeout(&addr, PROBE_TIMEOUT).is_ok(),
      &mut findings,
    );
    assert_eq!(findings.len(), 3);
    assert!(
      findings
        .iter()
        .any(|f| f.target == "rocket.ts.net:443/sessions")
    );
    assert!(findings.iter().any(|f| f.target == "rocket.ts.net:443/tls"));
    assert!(findings.iter().any(|f| f.target == "framework.ts.net:443/"));
    assert!(
      findings
        .iter()
        .all(|f| f.detail.contains(&dead_port.to_string()))
    );
    Ok(())
  }

  #[test]
  fn detects_oversized_caches_and_stale_gcroots() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let home = dir.path().join("home");
    let auto = dir.path().join("auto");
    let per_user = dir.path().join("per-user");
    let external_go_cache = dir.path().join("external-go-cache");
    fs::create_dir_all(&external_go_cache)?;
    fs::create_dir_all(home.join(".cache"))?;
    symlink(&external_go_cache, home.join(".cache/go-build"))?;
    fs::create_dir_all(home.join(".local/share/Trash/files"))?;
    fs::create_dir_all(home.join(".cache/dotfiles-tests"))?;
    fs::create_dir_all(home.join(".local/state/home-manager/gcroots"))?;
    fs::create_dir_all(home.join(".t3/scratch"))?;
    fs::create_dir_all(&auto)?;
    fs::create_dir_all(&per_user)?;

    fs::write(external_go_cache.join("blob"), vec![0u8; 2048])?;
    fs::write(home.join(".local/share/Trash/files/old"), vec![0u8; 1024])?;
    fs::write(home.join(".cache/dotfiles-tests/note"), b"hi")?;

    let current_home = home.join(".local/state/home-manager/gcroots/current-home");
    fs::write(&current_home, b"ok")?;
    symlink(&current_home, auto.join("keep-current"))?;

    // Dangling auto GC roots no longer pin store paths and must be ignored.
    let dangling_auto = home.join(".cache/removed-result");
    symlink(&dangling_auto, auto.join("dangling-result"))?;

    // Broken per-user GC root is user-owned and must be flagged.
    symlink(
      dir.path().join("missing-target"),
      per_user.join("stale-link"),
    )?;

    let scratch = home.join(".t3/scratch/old-gcroot");
    fs::write(&scratch, b"stale")?;
    symlink(&scratch, auto.join("stale-scratch"))?;

    let mut findings = Vec::new();
    check_caches(&home, None, 1024, 512, &mut findings);
    check_gcroots(&home, &auto, Some(&per_user), &mut findings);

    assert_eq!(findings.len(), 5);
    assert_eq!(findings.iter().filter(|f| f.category == "cache").count(), 3);
    assert_eq!(
      findings.iter().filter(|f| f.category == "gcroot").count(),
      2
    );
    Ok(())
  }

  #[test]
  fn resolves_gocache_env_and_still_monitors_default_cache() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let home = dir.path().join("home");
    let default_go = home.join(".cache/go-build");
    let relocated_go = dir.path().join("data-go-build");
    fs::create_dir_all(&default_go)?;
    fs::create_dir_all(&relocated_go)?;
    fs::write(default_go.join("stray"), vec![0u8; 2048])?;
    fs::write(relocated_go.join("active"), vec![0u8; 2048])?;

    // "off" and relative values fall back to default only.
    assert_eq!(
      go_cache_dirs(&home, Some(OsStr::new("off"))),
      vec![default_go.clone()]
    );
    assert_eq!(
      go_cache_dirs(&home, Some(OsStr::new("relative/go"))),
      vec![default_go.clone()]
    );
    assert_eq!(
      go_cache_dirs(&home, Some(OsStr::new(""))),
      vec![default_go.clone()]
    );

    // Identical path deduplicates to a single entry.
    assert_eq!(
      go_cache_dirs(&home, Some(default_go.as_os_str())),
      vec![default_go.clone()]
    );

    // Distinct relocated GOCACHE flags both relocated and stray default caches.
    let mut findings = Vec::new();
    check_caches(
      &home,
      Some(relocated_go.as_os_str()),
      1024,
      1024,
      &mut findings,
    );
    assert_eq!(findings.len(), 2);
    assert!(
      findings
        .iter()
        .any(|f| f.target == relocated_go.display().to_string())
    );
    assert!(
      findings
        .iter()
        .any(|f| f.target == default_go.display().to_string())
    );
    Ok(())
  }
}
