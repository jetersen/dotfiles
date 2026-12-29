//! Standard-runtime Linux system probes used by the startup card.
use std::{env, fs, io, path::Path, thread};

pub struct Colors {
  pub reset: &'static str,
  pub blue: &'static str,
  pub cyan: &'static str,
  pub green: &'static str,
  pub yellow: &'static str,
  pub red: &'static str,
  pub magenta: &'static str,
}

impl Colors {
  pub const fn new(no_color: bool) -> Self {
    if no_color {
      Self {
        reset: "",
        blue: "",
        cyan: "",
        green: "",
        yellow: "",
        red: "",
        magenta: "",
      }
    } else {
      Self {
        reset: "\x1b[0m",
        blue: "\x1b[34m",
        cyan: "\x1b[36m",
        green: "\x1b[32m",
        yellow: "\x1b[33m",
        red: "\x1b[31m",
        magenta: "\x1b[35m",
      }
    }
  }
}

pub fn color_dots(c: &Colors) -> String {
  const GLYPH: &str = "";
  format!(
    "{}{GLYPH}  {}{GLYPH}  {}{GLYPH}  {}{GLYPH}  {}{GLYPH}  {}{GLYPH}  {}",
    c.blue, c.cyan, c.green, c.yellow, c.red, c.magenta, c.reset
  )
}

pub struct UtsInfo {
  pub sysname: String,
  pub nodename: String,
  pub release: String,
  pub machine: String,
}

pub fn uname() -> UtsInfo {
  let u = rustix::system::uname();
  let field = |value: &std::ffi::CStr, fallback: &str| {
    value
      .to_str()
      .ok()
      .filter(|s| !s.is_empty())
      .unwrap_or(fallback)
      .to_owned()
  };
  UtsInfo {
    sysname: field(u.sysname(), "Unknown"),
    nodename: field(u.nodename(), "unknown_host"),
    release: field(u.release(), "Unknown"),
    machine: field(u.machine(), "Unknown"),
  }
}

pub fn username_and_hostname(uts: &UtsInfo, c: &Colors) -> String {
  let user = env::var("USER")
    .ok()
    .filter(|s| !s.is_empty())
    .unwrap_or_else(|| "unknown_user".to_owned());
  format!(
    "{}{user}{}@{}{}{}",
    c.yellow, c.red, c.green, uts.nodename, c.reset
  )
}

pub fn kernel_info(uts: &UtsInfo) -> String {
  format!("{} {} ({})", uts.sysname, uts.release, uts.machine)
}

pub fn os_pretty_name() -> String {
  let Ok(content) = fs::read_to_string("/etc/os-release") else {
    return "Unknown".to_owned();
  };
  parse_os_pretty_name(&content)
}

fn parse_os_pretty_name(content: &str) -> String {
  content
    .lines()
    .find_map(|line| {
      let value = line.strip_prefix("PRETTY_NAME=")?;
      Some(
        value
          .strip_prefix('"')
          .and_then(|s| s.strip_suffix('"'))
          .unwrap_or(value)
          .to_owned(),
      )
    })
    .unwrap_or_else(|| "Unknown".to_owned())
}

pub fn uptime() -> String {
  let secs = u64::try_from(rustix::system::sysinfo().uptime).unwrap_or(0);
  format_uptime(secs)
}

fn format_uptime(secs: u64) -> String {
  let days = secs / 86_400;
  let hours = (secs / 3_600) % 24;
  let minutes = (secs / 60) % 60;
  let mut parts = Vec::with_capacity(3);
  if days > 0 {
    parts.push(format!("{days} {}", if days == 1 { "day" } else { "days" }));
  }
  if hours > 0 {
    parts.push(format!(
      "{hours} {}",
      if hours == 1 { "hour" } else { "hours" }
    ));
  }
  if minutes > 0 {
    parts.push(format!(
      "{minutes} {}",
      if minutes == 1 { "minute" } else { "minutes" }
    ));
  }
  if parts.is_empty() {
    "less than a minute".to_owned()
  } else {
    parts.join(", ")
  }
}

pub fn shell_name() -> String {
  let shell = env::var("SHELL").unwrap_or_default();
  if shell.is_empty() {
    "unknown_shell".to_owned()
  } else {
    shell.rsplit('/').next().unwrap_or(&shell).to_owned()
  }
}

pub fn desktop_info() -> String {
  let desktop = env::var("XDG_CURRENT_DESKTOP").ok();
  let session = env::var("XDG_SESSION_TYPE").ok();
  format_desktop(desktop.as_deref(), session.as_deref())
}

fn format_desktop(desktop: Option<&str>, session: Option<&str>) -> String {
  let desktop = desktop
    .filter(|s| !s.is_empty())
    .map_or("Unknown", |s| s.strip_prefix("none+").unwrap_or(s));
  let backend = session.filter(|s| !s.is_empty()).unwrap_or("Unknown");
  let mut chars = backend.chars();
  let titled = match chars.next() {
    Some(first) => format!("{}{}", first.to_ascii_uppercase(), chars.as_str()),
    None => String::new(),
  };
  format!("{desktop} ({titled})")
}

pub fn cpu_name() -> String {
  let Ok(cpuinfo) = fs::read_to_string("/proc/cpuinfo") else {
    return String::new();
  };
  let Some(mut name) = extract_cpu_model(&cpuinfo) else {
    return String::new();
  };
  if let Some(mhz) = max_cpu_freq_mhz(&cpuinfo) {
    let rounded = (mhz + 5) / 10;
    name.push_str(&format!(" @ {}.{:02} GHz", rounded / 100, rounded % 100));
  }
  name
}

fn extract_cpu_model(cpuinfo: &str) -> Option<String> {
  for key in [
    "model name",
    "Model Name",
    "uarch",
    "cpu model",
    "isa",
    "cpu",
    "machine",
    "vendor_id",
  ] {
    if let Some(val) = cpuinfo_field(cpuinfo, key) {
      let trimmed = trim_cpu_name(val);
      if !trimmed.is_empty() {
        return Some(trimmed.to_owned());
      }
    }
  }
  None
}

fn cpuinfo_field<'a>(cpuinfo: &'a str, key: &str) -> Option<&'a str> {
  cpuinfo.lines().find_map(|line| {
    let rest = line.strip_prefix(key)?;
    let rest = rest.trim_start_matches([' ', '\t']);
    rest.strip_prefix(':').map(str::trim)
  })
}

fn trim_cpu_name(name: &str) -> &str {
  let mut s = name.trim();
  for suffix in [" Processor", " CPU"] {
    if let Some(stripped) = s.strip_suffix(suffix) {
      s = stripped.trim_end();
      break;
    }
  }
  for suffix in ["(R)", "(TM)", "(tm)"] {
    if let Some(stripped) = s.strip_suffix(suffix) {
      s = stripped.trim_end();
      break;
    }
  }
  if let Some(before) = s.strip_suffix("-Core") {
    let digits_trimmed = before.trim_end_matches(|c: char| c.is_ascii_digit());
    if digits_trimmed.len() < before.len() && digits_trimmed.ends_with(' ') {
      s = digits_trimmed.trim_end();
    }
  }
  s.trim()
}

fn max_cpu_freq_mhz(cpuinfo: &str) -> Option<u32> {
  let mut max_khz = 0u32;
  for cpu in 0u32..256 {
    let path = format!("/sys/devices/system/cpu/cpu{cpu}/cpufreq/cpuinfo_max_freq");
    let Ok(text) = fs::read_to_string(&path) else {
      if cpu == 0 {
        continue;
      }
      break;
    };
    if let Ok(khz) = text.trim().parse::<u32>() {
      max_khz = max_khz.max(khz);
    }
  }
  if max_khz > 0 {
    return Some(max_khz / 1000);
  }
  for key in ["cpu MHz", "cpu MHz dynamic", "cpu MHz static", "CPU MHz"] {
    if let Some(val) = cpuinfo_field(cpuinfo, key)
      && let Some(mhz) = val.split('.').next().and_then(|n| n.parse::<u32>().ok())
      && mhz > 0
    {
      return Some(mhz);
    }
  }
  None
}

pub fn cpu_cores() -> String {
  let threads = thread::available_parallelism()
    .map(|n| n.get() as u32)
    .unwrap_or(1);
  let smt_width = count_cpulist_file(Path::new(
    "/sys/devices/system/cpu/cpu0/topology/thread_siblings_list",
  ))
  .filter(|&w| w > 0)
  .unwrap_or(1);
  let cores = threads / smt_width;
  let pe = count_cpulist_file(Path::new("/sys/devices/cpu_core/cpus")).and_then(|p| {
    let e = count_cpulist_file(Path::new("/sys/devices/cpu_atom/cpus")).unwrap_or(0);
    (p > 0 || e > 0).then_some((p, e))
  });
  format_cores(cores, pe, threads)
}

fn count_cpulist_file(path: &Path) -> Option<u32> {
  let text = fs::read_to_string(path).ok()?;
  parse_cpulist(&text)
}

fn parse_cpulist(text: &str) -> Option<u32> {
  let trimmed = text.trim();
  if trimmed.is_empty() {
    return None;
  }
  let mut count = 0u32;
  for part in trimmed.split(',') {
    if let Some((start, end)) = part.split_once('-') {
      let start = start.trim().parse::<u32>().ok()?;
      let end = end.trim().parse::<u32>().ok()?;
      if end >= start {
        count += end - start + 1;
      }
    } else {
      let _ = part.trim().parse::<u32>().ok()?;
      count += 1;
    }
  }
  Some(count)
}

fn format_cores(cores: u32, pe: Option<(u32, u32)>, threads: u32) -> String {
  let mut out = format!("{cores} cores");
  if let Some((p, e)) = pe {
    out.push_str(&format!(" ({p}p/{e}e)"));
  }
  if threads != cores {
    out.push_str(&format!(", {threads} threads"));
  }
  out
}

pub fn memory_usage(c: &Colors) -> io::Result<String> {
  let text = fs::read_to_string("/proc/meminfo")?;
  let kb = |key: &str| {
    text
      .lines()
      .find_map(|line| {
        line
          .strip_prefix(key)?
          .split_whitespace()
          .next()?
          .parse::<f64>()
          .ok()
      })
      .unwrap_or(0.0)
  };
  let total = kb("MemTotal:") / 1_048_576.0;
  let available = kb("MemAvailable:") / 1_048_576.0;
  let used = (total - available).max(0.0);
  let pct = if total > 0.0 {
    (used / total * 100.0).round() as u64
  } else {
    0
  };
  Ok(format!(
    "{used:.2} GiB / {total:.2} GiB ({}{pct}%{})",
    c.cyan, c.reset
  ))
}

pub fn root_disk_usage(c: &Colors) -> io::Result<String> {
  let stat = rustix::fs::statfs("/").map_err(io::Error::from)?;
  let block = u64::try_from(stat.f_bsize).unwrap_or(0) as f64;
  let total = block * stat.f_blocks as f64 / 1_073_741_824.0;
  let avail = block * stat.f_bavail as f64 / 1_073_741_824.0;
  let used = (total - avail).max(0.0);
  let pct = if total > 0.0 {
    (used / total * 100.0) as u64
  } else {
    0
  };
  Ok(format!(
    "{used:.2} GiB / {total:.2} GiB ({}{pct}%{})",
    c.cyan, c.reset
  ))
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn trims_vendor_cpu_suffixes() {
    assert_eq!(
      trim_cpu_name("AMD Ryzen 7 9800X3D 8-Core Processor"),
      "AMD Ryzen 7 9800X3D"
    );
    assert_eq!(
      trim_cpu_name("Intel(R) Core(TM) i7-1370P CPU"),
      "Intel(R) Core(TM) i7-1370P"
    );
  }

  #[test]
  fn parses_cpulist_ranges_and_singles() {
    assert_eq!(parse_cpulist("0-7,16-23\n"), Some(16));
    assert_eq!(parse_cpulist("0,8\n"), Some(2));
    assert_eq!(parse_cpulist(""), None);
  }

  #[test]
  fn formats_uptime_and_desktop() {
    assert_eq!(format_uptime(0), "less than a minute");
    assert_eq!(
      format_uptime(86_400 + 3_600 + 60),
      "1 day, 1 hour, 1 minute"
    );
    assert_eq!(format_uptime(3 * 86_400 + 5 * 60), "3 days, 5 minutes");
    assert_eq!(
      format_desktop(Some("none+niri"), Some("wayland")),
      "niri (Wayland)"
    );
    assert_eq!(format_desktop(None, None), "Unknown (Unknown)");
  }

  #[test]
  fn parses_os_pretty_name() {
    assert_eq!(
      parse_os_pretty_name("NAME=NixOS\nPRETTY_NAME=\"NixOS 26.11 (Zokor)\"\n"),
      "NixOS 26.11 (Zokor)"
    );
  }
}
