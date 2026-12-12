use serde::Deserialize;
use std::collections::BTreeMap;

#[derive(Deserialize)]
struct Output {
  make: String,
  model: String,
  current_mode: Option<usize>,
  modes: Vec<Mode>,
  logical: Option<Logical>,
  physical_size: Option<[u32; 2]>,
}

#[derive(Deserialize)]
struct Mode {
  width: u32,
  height: u32,
  refresh_rate: u32,
}

#[derive(Deserialize)]
struct Logical {
  scale: f64,
}

pub fn parse(text: &str, models: &BTreeMap<String, String>) -> Vec<String> {
  let Ok(outputs) = serde_json::from_str::<BTreeMap<String, Output>>(text) else {
    return Vec::new();
  };
  outputs
    .into_iter()
    .filter_map(|(connector, output)| {
      let mode = output.modes.get(output.current_mode?)?;
      let name = models.get(&connector).cloned().unwrap_or_else(|| {
        format!("{} {}", output.make, output.model)
          .trim()
          .to_owned()
      });
      let mut row = format!(
        "{name} ({connector}): {}x{} @ {:.3} Hz",
        mode.width,
        mode.height,
        f64::from(mode.refresh_rate) / 1000.0
      );
      if let Some(logical) = output.logical {
        row.push_str(&format!(", {}x", logical.scale));
      }
      if let Some([width, height]) = output.physical_size {
        row.push_str(&format!(", {width}x{height} mm"));
      }
      Some(row)
    })
    .collect()
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn use_edid_and_current_mode_and_skip_disabled_outputs() {
    let outputs = r#"{
      "DP-1": {"make":"LG","model":"Panel","current_mode":1,
        "modes":[{"width":800,"height":600,"refresh_rate":60000},{"width":3440,"height":1440,"refresh_rate":240085}],
        "logical":{"scale":1.5},"physical_size":[800,330]},
      "DP-2": {"make":"Other","model":"Off","current_mode":null,"modes":[]},
      "eDP-1": {"make":"Internal","model":"Panel","current_mode":0,
        "modes":[{"width":2880,"height":1920,"refresh_rate":120000}]}
    }"#;
    let models = BTreeMap::from([("DP-1".into(), "LG ULTRAGEAR+ [GSM780D]".into())]);
    assert_eq!(
      parse(outputs, &models),
      [
        "LG ULTRAGEAR+ [GSM780D] (DP-1): 3440x1440 @ 240.085 Hz, 1.5x, 800x330 mm",
        "Internal Panel (eDP-1): 2880x1920 @ 120.000 Hz",
      ]
    );
  }
}
