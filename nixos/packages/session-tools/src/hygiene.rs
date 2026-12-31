use super::*;
use chrono::{DateTime, Utc};
use serde::Serialize;
use std::{
  collections::BTreeSet,
  ffi::OsStr,
  net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, TcpStream},
  os::unix::fs::MetadataExt,
  time::Instant,
};

const GO_CACHE_THRESHOLD_BYTES: u64 = 2 * (1 << 30);
const TRASH_THRESHOLD_BYTES: u64 = 256 * (1 << 20);
const GIT_TMP_PACK_WARN_BYTES: u64 = 1 << 30;
const GIT_TMP_PACK_ERROR_BYTES: u64 = 50 * (1 << 30);
const GIT_TMP_PACK_MAX_DEPTH: usize = 5;
const GIT_TMP_PACK_MAX_ENTRIES: usize = 20_000;
const TAILSCALE_KEY_EXPIRY_WARN_DAYS: i64 = 14;
const ORPHAN_SERVER_MIN_AGE_SECS: u64 = 24 * 3600;
const RAM_CARVEOUT_MIN_PERCENT: u64 = 75;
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

fn inspect_tailscale_key_expiry_json(raw: &[u8], now: DateTime<Utc>, findings: &mut Vec<Finding>) {
  let Ok(value) = serde_json::from_slice::<Value>(raw) else {
    return;
  };
  let Some(expiry_str) = value
    .get("Self")
    .and_then(|s| s.get("KeyExpiry"))
    .and_then(Value::as_str)
    .map(str::trim)
    .filter(|s| !s.is_empty())
  else {
    return;
  };
  let Ok(expiry) = DateTime::parse_from_rfc3339(expiry_str) else {
    return;
  };
  let expiry_utc = expiry.with_timezone(&Utc);
  let remaining = expiry_utc.signed_duration_since(now);
  let date_label = expiry_utc.format("%Y-%m-%d");
  if remaining.num_seconds() <= 0 {
    findings.push(Finding {
      category: "tailscale",
      severity: "error",
      target: "KeyExpiry".into(),
      detail: format!(
        "Tailscale node key expired on {date_label}; re-authenticate and disable key expiry"
      ),
    });
  } else if remaining.num_days() < TAILSCALE_KEY_EXPIRY_WARN_DAYS {
    let days = remaining.num_days();
    findings.push(Finding {
      category: "tailscale",
      severity: "warn",
      target: "KeyExpiry".into(),
      detail: format!(
        "Tailscale node key expires in {days} day(s) ({date_label}); disable key expiry in admin console"
      ),
    });
  }
}

fn check_tailscale_key_expiry(findings: &mut Vec<Finding>) {
  let Ok(out) = Command::new("tailscale")
    .args(["status", "--json"])
    .output()
  else {
    return;
  };
  if !out.status.success() || out.stdout.is_empty() {
    return;
  }
  inspect_tailscale_key_expiry_json(&out.stdout, Utc::now(), findings);
}

fn inspect_kernel_health_logs(kernel_log: &str, oomd_log: &str, findings: &mut Vec<Finding>) {
  let mut oom_count = 0usize;
  let mut last_oom: Option<&str> = None;
  let mut stall_count = 0usize;
  let mut last_stall: Option<&str> = None;

  for line in kernel_log.lines() {
    if line.contains("Out of memory: Killed process ") || line.contains("oom-kill:constraint=") {
      oom_count += 1;
      last_oom = Some(line.trim());
    } else if line.contains("blocked for more than ") && line.contains("INFO: task ") {
      stall_count += 1;
      last_stall = Some(line.trim());
    }
  }

  let mut oomd_count = 0usize;
  let mut last_oomd: Option<&str> = None;
  for line in oomd_log.lines() {
    if line.contains("Killed ") && line.contains(" due to memory pressure") {
      oomd_count += 1;
      last_oomd = Some(line.trim());
    }
  }

  if oom_count > 0 {
    let snippet = last_oom.unwrap_or_default();
    findings.push(Finding {
      category: "kernel",
      severity: "warn",
      target: "kernel-oom".into(),
      detail: format!("{oom_count} kernel OOM event(s) in last 30d (latest: {snippet})"),
    });
  }
  if oomd_count > 0 {
    let snippet = last_oomd.unwrap_or_default();
    findings.push(Finding {
      category: "kernel",
      severity: "warn",
      target: "systemd-oomd".into(),
      detail: format!("{oomd_count} systemd-oomd kill(s) in last 30d (latest: {snippet})"),
    });
  }
  if stall_count > 0 {
    let snippet = last_stall.unwrap_or_default();
    findings.push(Finding {
      category: "kernel",
      severity: "warn",
      target: "io-stall".into(),
      detail: format!("{stall_count} hung-task I/O stall(s) in last 30d (latest: {snippet})"),
    });
  }
}

fn check_kernel_health(findings: &mut Vec<Finding>) {
  let kernel_log = Command::new("journalctl")
    .args([
      "--since",
      "30 days ago",
      "--no-pager",
      "--output=cat",
      "-q",
      "-k",
    ])
    .output()
    .ok()
    .filter(|o| o.status.success())
    .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
    .unwrap_or_default();
  let oomd_log = Command::new("journalctl")
    .args([
      "--since",
      "30 days ago",
      "--no-pager",
      "--output=cat",
      "-q",
      "-u",
      "systemd-oomd.service",
    ])
    .output()
    .ok()
    .filter(|o| o.status.success())
    .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
    .unwrap_or_default();
  inspect_kernel_health_logs(&kernel_log, &oomd_log, findings);
}

fn scan_pstore_dir(dir: &Path, running_kernel: &str, findings: &mut Vec<Finding>) {
  if running_kernel.is_empty() || !dir.is_dir() {
    return;
  }
  let mut stack: Vec<(PathBuf, usize)> = vec![(dir.to_path_buf(), 0)];
  while let Some((path, depth)) = stack.pop() {
    let Ok(entries) = fs::read_dir(&path) else {
      continue;
    };
    let mut children: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    children.sort();
    for child in children {
      let Ok(meta) = fs::symlink_metadata(&child) else {
        continue;
      };
      if meta.file_type().is_dir() && depth < 2 {
        stack.push((child, depth + 1));
      } else if meta.file_type().is_file() {
        let name = child.file_name().and_then(OsStr::to_str).unwrap_or("");
        if name != "dmesg.txt" && !name.starts_with("dmesg-") {
          continue;
        }
        let Ok(bytes) = fs::read(&child) else {
          continue;
        };
        let text = String::from_utf8_lossy(&bytes);
        let has_crash = text.contains("Kernel panic -")
          || text.contains("BUG: ")
          || text.contains("Oops: ")
          || text.contains("general protection fault");
        if has_crash && text.contains(running_kernel) {
          findings.push(Finding {
            category: "kernel-crash",
            severity: "warn",
            target: child.display().to_string(),
            detail: format!("pstore crash dump matches running kernel {running_kernel}"),
          });
        }
      }
    }
  }
}

fn check_pstore_crashes(findings: &mut Vec<Finding>) {
  let Ok(release) = fs::read_to_string("/proc/sys/kernel/osrelease") else {
    return;
  };
  scan_pstore_dir(
    Path::new("/var/lib/systemd/pstore"),
    release.trim(),
    findings,
  );
}

fn is_dev_server_cmdline(cmdline: &str) -> bool {
  let lower = cmdline.to_ascii_lowercase();
  if lower.is_empty()
    || lower.contains("tmux")
    || lower.contains("screen ")
    || lower.starts_with("tail ")
    || lower.starts_with("rg ")
    || lower.starts_with("grep ")
  {
    return false;
  }
  const PATTERNS: &[&str] = &[
    "next-server",
    "next dev",
    "webpack-dev-server",
    "storybook",
    "wrangler dev",
    "trunk serve",
    "cargo watch",
    "dotnet watch",
    "uvicorn",
    "http.server",
    "flask run",
    "vite/bin/vite.js",
  ];
  if PATTERNS.iter().any(|p| lower.contains(p)) {
    return true;
  }
  // Match standalone `vite` dev/preview invocations without flagging unrelated vite-plus commands.
  lower
    .split_whitespace()
    .any(|tok| tok == "vite" || tok.ends_with("/vite"))
}

fn is_dedicated_service_cgroup(cgroup: &str) -> bool {
  // Dedicated user/system services (other than t3code.service, where ad-hoc agent
  // background commands live) are intentionally managed by systemd.
  let Some(unit) = cgroup.rsplit('/').next() else {
    return false;
  };
  unit.ends_with(".service") && unit != "t3code.service"
}

fn classify_orphan_dev_server(
  pid: u32,
  ppid: u32,
  user_manager_pid: Option<u32>,
  age_secs: u64,
  cgroup: &str,
  cmdline: &str,
) -> Option<Finding> {
  if age_secs < ORPHAN_SERVER_MIN_AGE_SECS {
    return None;
  }
  let reparented = ppid == 1 || user_manager_pid.is_some_and(|mgr| ppid == mgr);
  if !reparented || is_dedicated_service_cgroup(cgroup) || !is_dev_server_cmdline(cmdline) {
    return None;
  }
  let hours = age_secs / 3600;
  let preview: String = cmdline.chars().take(120).collect();
  Some(Finding {
    category: "orphan-server",
    severity: "warn",
    target: format!("pid:{pid}"),
    detail: format!("orphaned dev server running {hours}h: {preview}"),
  })
}

fn parse_proc_stat(stat: &str) -> Option<(u32, u64)> {
  // Format: "<pid> (<comm>) <state> <ppid> ... <starttime (field 22)>"
  let close = stat.rfind(')')?;
  let rest = stat.get(close + 2..)?;
  let fields: Vec<&str> = rest.split_whitespace().collect();
  let ppid: u32 = fields.get(1)?.parse().ok()?;
  let starttime_ticks: u64 = fields.get(19)?.parse().ok()?;
  Some((ppid, starttime_ticks))
}

fn clock_ticks_per_second() -> u64 {
  Command::new("getconf")
    .arg("CLK_TCK")
    .output()
    .ok()
    .filter(|o| o.status.success())
    .and_then(|o| {
      String::from_utf8_lossy(&o.stdout)
        .trim()
        .parse::<u64>()
        .ok()
    })
    .filter(|&v| v > 0)
    .unwrap_or(100)
}

fn check_orphan_dev_servers(findings: &mut Vec<Finding>) {
  let Ok(uptime_raw) = fs::read_to_string("/proc/uptime") else {
    return;
  };
  let Some(uptime_secs) = uptime_raw
    .split_whitespace()
    .next()
    .and_then(|s| s.parse::<f64>().ok())
    .map(|v| v as u64)
  else {
    return;
  };
  let clk_tck = clock_ticks_per_second();
  let uid = rustix::process::getuid().as_raw();
  let user_manager_pid = Command::new("systemctl")
    .args([
      "show",
      &format!("user@{uid}.service"),
      "--property=MainPID",
      "--value",
    ])
    .output()
    .ok()
    .filter(|o| o.status.success())
    .and_then(|o| {
      String::from_utf8_lossy(&o.stdout)
        .trim()
        .parse::<u32>()
        .ok()
    })
    .filter(|&p| p > 0);

  let Ok(entries) = fs::read_dir("/proc") else {
    return;
  };
  for entry in entries.flatten() {
    let Some(pid) = entry
      .file_name()
      .to_str()
      .and_then(|s| s.parse::<u32>().ok())
    else {
      continue;
    };
    let path = entry.path();
    if fs::metadata(&path).map(|m| m.uid()).ok() != Some(uid) {
      continue;
    }
    let Ok(stat) = fs::read_to_string(path.join("stat")) else {
      continue;
    };
    let Some((ppid, start_ticks)) = parse_proc_stat(&stat) else {
      continue;
    };
    let start_secs = start_ticks / clk_tck;
    let age_secs = uptime_secs.saturating_sub(start_secs);
    if age_secs < ORPHAN_SERVER_MIN_AGE_SECS {
      continue;
    }
    let Ok(cmdline_bytes) = fs::read(path.join("cmdline")) else {
      continue;
    };
    let cmdline = cmdline_bytes
      .split(|&b| b == 0)
      .filter(|part| !part.is_empty())
      .map(|part| String::from_utf8_lossy(part).into_owned())
      .collect::<Vec<_>>()
      .join(" ");
    let cgroup = fs::read_to_string(path.join("cgroup")).unwrap_or_default();
    let cgroup_path = cgroup
      .lines()
      .next()
      .and_then(|line| line.split(':').nth(2))
      .unwrap_or("");
    if let Some(finding) =
      classify_orphan_dev_server(pid, ppid, user_manager_pid, age_secs, cgroup_path, &cmdline)
    {
      findings.push(finding);
    }
  }
}

fn scan_git_tmp_packs(
  roots: &[PathBuf],
  warn_bytes: u64,
  error_bytes: u64,
  findings: &mut Vec<Finding>,
) {
  const SKIP_DIRS: &[&str] = &[
    "node_modules",
    "target",
    ".venv",
    "dist",
    "build",
    "Library",
    "Temp",
    "Logs",
  ];
  let mut total_bytes = 0u64;
  let mut file_count = 0usize;
  let mut visited = 0usize;
  let mut stack: Vec<(PathBuf, usize)> = roots
    .iter()
    .filter(|p| p.is_dir())
    .map(|p| (p.clone(), 0))
    .collect();

  while let Some((dir, depth)) = stack.pop() {
    if visited >= GIT_TMP_PACK_MAX_ENTRIES {
      break;
    }
    let Ok(entries) = fs::read_dir(&dir) else {
      continue;
    };
    for entry in entries.flatten() {
      visited += 1;
      if visited >= GIT_TMP_PACK_MAX_ENTRIES {
        break;
      }
      let path = entry.path();
      let Ok(meta) = fs::symlink_metadata(&path) else {
        continue;
      };
      let name = entry.file_name();
      let name_str = name.to_string_lossy();
      if meta.file_type().is_dir() {
        if name_str == ".git" {
          let pack_dir = path.join("objects/pack");
          if let Ok(packs) = fs::read_dir(&pack_dir) {
            for pack in packs.flatten() {
              if pack.file_name().to_string_lossy().starts_with("tmp_pack_")
                && let Ok(pmeta) = fs::symlink_metadata(pack.path())
                && pmeta.file_type().is_file()
              {
                total_bytes = total_bytes.saturating_add(pmeta.len());
                file_count += 1;
              }
            }
          }
          continue;
        }
        if depth < GIT_TMP_PACK_MAX_DEPTH && !SKIP_DIRS.contains(&name_str.as_ref()) {
          stack.push((path, depth + 1));
        }
      }
    }
  }

  if total_bytes >= warn_bytes {
    let severity = if total_bytes >= error_bytes {
      "error"
    } else {
      "warn"
    };
    findings.push(Finding {
      category: "git-tmp-packs",
      severity,
      target: "tmp_pack_*".into(),
      detail: format!(
        "{} across {file_count} leftover Git tmp_pack file(s)",
        format_bytes(total_bytes)
      ),
    });
  }
}

fn parse_memtotal_bytes(meminfo: &str) -> Option<u64> {
  for line in meminfo.lines() {
    if let Some(rest) = line.strip_prefix("MemTotal:") {
      let kb: u64 = rest.split_whitespace().next()?.parse().ok()?;
      return Some(kb.saturating_mul(1024));
    }
  }
  None
}

fn parse_dmidecode_dimm_bytes(dmidecode_out: &str) -> u64 {
  let mut total = 0u64;
  for line in dmidecode_out.lines() {
    let trimmed = line.trim();
    let Some(rest) = trimmed.strip_prefix("Size:") else {
      continue;
    };
    let mut parts = rest.split_whitespace();
    let (Some(num_str), Some(unit)) = (parts.next(), parts.next()) else {
      continue;
    };
    let Ok(num) = num_str.parse::<u64>() else {
      continue;
    };
    let mult = match unit {
      "GB" => 1u64 << 30,
      "MB" => 1u64 << 20,
      "TB" => 1u64 << 40,
      _ => continue,
    };
    total = total.saturating_add(num.saturating_mul(mult));
  }
  total
}

fn inspect_ram_carveout(meminfo: &str, dmidecode_out: &str, findings: &mut Vec<Finding>) {
  let Some(usable) = parse_memtotal_bytes(meminfo) else {
    return;
  };
  let installed = parse_dmidecode_dimm_bytes(dmidecode_out);
  if installed == 0 {
    return;
  }
  let pct = usable.saturating_mul(100) / installed;
  if pct < RAM_CARVEOUT_MIN_PERCENT {
    findings.push(Finding {
      category: "ram",
      severity: "warn",
      target: "MemTotal".into(),
      detail: format!(
        "only {} of {} installed RAM visible ({pct}%); check BIOS iGPU UMA carveout",
        format_bytes(usable),
        format_bytes(installed)
      ),
    });
  }
}

fn check_ram_carveout(findings: &mut Vec<Finding>) {
  let Ok(meminfo) = fs::read_to_string("/proc/meminfo") else {
    return;
  };
  let Ok(out) = Command::new("dmidecode").args(["-t", "17"]).output() else {
    return;
  };
  if !out.status.success() {
    return;
  }
  inspect_ram_carveout(&meminfo, &String::from_utf8_lossy(&out.stdout), findings);
}

pub fn run(json_output: bool, check: bool) -> Result<()> {
  let started = Instant::now();
  let home_dir = home()?;
  let user = env::var("USER").ok();
  let mut findings = Vec::new();

  check_systemd_units(user.as_deref(), &mut findings);
  scan_systemd_user_dir(&home_dir.join(".config/systemd/user"), &mut findings);
  check_tailscale_serve(&mut findings);
  check_tailscale_key_expiry(&mut findings);
  check_kernel_health(&mut findings);
  check_pstore_crashes(&mut findings);
  check_orphan_dev_servers(&mut findings);
  check_ram_carveout(&mut findings);
  scan_git_tmp_packs(
    &[home_dir.join("git"), home_dir.join("worktrees")],
    GIT_TMP_PACK_WARN_BYTES,
    GIT_TMP_PACK_ERROR_BYTES,
    &mut findings,
  );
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

  #[test]
  fn detects_tailscale_key_expiry_thresholds() {
    let now = DateTime::parse_from_rfc3339("2026-12-31T00:00:00Z")
      .unwrap()
      .with_timezone(&Utc);

    let mut clean = Vec::new();
    inspect_tailscale_key_expiry_json(br#"{"Self":{"KeyExpiry":null}}"#, now, &mut clean);
    inspect_tailscale_key_expiry_json(
      br#"{"Self":{"KeyExpiry":"2027-04-01T18:23:01Z"}}"#,
      now,
      &mut clean,
    );
    assert!(clean.is_empty());

    let mut soon = Vec::new();
    inspect_tailscale_key_expiry_json(
      br#"{"Self":{"KeyExpiry":"2027-01-05T12:00:00Z"}}"#,
      now,
      &mut soon,
    );
    assert_eq!(soon.len(), 1);
    assert_eq!(soon[0].severity, "warn");
    assert!(soon[0].detail.contains("5 day(s)"));

    let mut expired = Vec::new();
    inspect_tailscale_key_expiry_json(
      br#"{"Self":{"KeyExpiry":"2026-12-30T00:00:00Z"}}"#,
      now,
      &mut expired,
    );
    assert_eq!(expired.len(), 1);
    assert_eq!(expired[0].severity, "error");
  }

  #[test]
  fn detects_kernel_oom_oomd_and_io_stalls() {
    let kernel_log = "\
normal boot line
Out of memory: Killed process 4242 (chrome) total-vm:8000000kB
INFO: task kworker/u16:2:99 blocked for more than 122 seconds.
";
    let oomd_log = "Killed /user.slice/user-1000.slice/app.slice due to memory pressure for /user.slice/user-1000.slice/app.slice being 90.00% > 80.00% for > 20s\n";
    let mut findings = Vec::new();
    inspect_kernel_health_logs(kernel_log, oomd_log, &mut findings);
    assert_eq!(findings.len(), 3);
    assert!(findings.iter().any(|f| f.target == "kernel-oom"));
    assert!(findings.iter().any(|f| f.target == "systemd-oomd"));
    assert!(findings.iter().any(|f| f.target == "io-stall"));
  }

  #[test]
  fn detects_pstore_crash_for_running_kernel_only() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let cur = dir.path().join("1793290459");
    let old = dir.path().join("1700000000");
    fs::create_dir_all(&cur)?;
    fs::create_dir_all(&old)?;
    fs::write(
      cur.join("dmesg.txt"),
      "Linux version 7.3.6-cachyos\nKernel panic - not syncing: mt7925_mac_sta_poll\n",
    )?;
    fs::write(
      old.join("dmesg.txt"),
      "Linux version 6.18.0\nKernel panic - not syncing: old crash\n",
    )?;
    let mut findings = Vec::new();
    scan_pstore_dir(dir.path(), "7.3.6-cachyos", &mut findings);
    assert_eq!(findings.len(), 1);
    assert!(findings[0].target.ends_with("1793290459/dmesg.txt"));
    Ok(())
  }

  #[test]
  fn classifies_orphaned_dev_servers_and_ignores_managed_services() {
    assert!(
      classify_orphan_dev_server(
        100,
        1,
        Some(900),
        30 * 3600,
        "/user.slice/user-1000.slice/user@1000.service/app.slice/t3code.service",
        "node /repo/node_modules/.bin/next dev -p 3000"
      )
      .is_some()
    );
    assert!(
      classify_orphan_dev_server(
        101,
        900,
        Some(900),
        48 * 3600,
        "/user.slice/user-1000.slice/session-1.scope",
        "python3 -m http.server 8000"
      )
      .is_some()
    );
    // Young process (<24h), dedicated service, and non-reparented process must be ignored.
    assert!(
      classify_orphan_dev_server(102, 1, Some(900), 3600, "/user.slice", "next dev").is_none()
    );
    assert!(
      classify_orphan_dev_server(
        103,
        900,
        Some(900),
        48 * 3600,
        "/user.slice/user@1000.service/app.slice/custom-web.service",
        "uvicorn app:main"
      )
      .is_none()
    );
    assert!(
      classify_orphan_dev_server(104, 5555, Some(900), 48 * 3600, "/user.slice", "next dev")
        .is_none()
    );
  }

  #[test]
  fn detects_git_tmp_pack_bloat_and_ram_carveout() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let pack_dir = dir.path().join("repo/.git/objects/pack");
    fs::create_dir_all(&pack_dir)?;
    fs::write(pack_dir.join("tmp_pack_abc123"), vec![0u8; 4096])?;
    fs::write(pack_dir.join("pack-keep.pack"), vec![0u8; 8192])?;
    let mut findings = Vec::new();
    scan_git_tmp_packs(&[dir.path().to_path_buf()], 2048, 8192, &mut findings);
    assert_eq!(findings.len(), 1);
    assert_eq!(findings[0].category, "git-tmp-packs");
    assert_eq!(findings[0].severity, "warn");

    let mut ram_findings = Vec::new();
    let meminfo = "MemTotal:       62914560 kB\n"; // 60 GiB
    let dimms_ok = "\tSize: 32 GB\n\tSize: 32 GB\n"; // 64 GiB -> 93%
    inspect_ram_carveout(meminfo, dimms_ok, &mut ram_findings);
    assert!(ram_findings.is_empty());

    let dimms_carved = "\tSize: 64 GB\n\tSize: 64 GB\n"; // 128 GiB -> 46%
    inspect_ram_carveout(meminfo, dimms_carved, &mut ram_findings);
    assert_eq!(ram_findings.len(), 1);
    assert_eq!(ram_findings[0].category, "ram");
    Ok(())
  }
}
