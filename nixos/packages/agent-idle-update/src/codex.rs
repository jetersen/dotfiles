use crate::Result;
use serde::Deserialize;
use serde_json::{Value, from_value, json};
use std::{env, os::unix::net::UnixStream, time::Duration};
use tungstenite::{Message, WebSocket};

#[derive(Deserialize)]
struct Page<T> {
  data: Vec<T>,
  #[serde(rename = "nextCursor")]
  next: Option<String>,
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
enum Status {
  Idle,
  SystemError,
  #[serde(other)]
  Busy,
}

fn idle(mut call: impl FnMut(&str, Value) -> Result<Value>) -> Result<bool> {
  let mut cursor = None;
  loop {
    let page: Page<String> = from_value(call("thread/loaded/list", json!({"cursor": cursor}))?)?;
    for id in page.data {
      let mut read = call(
        "thread/read",
        json!({"threadId": id, "includeTurns": false}),
      )?;
      let status: Status = from_value(read["thread"]["status"].take())?;
      if matches!(status, Status::Busy) {
        return Ok(false);
      }
      let queue: Page<serde::de::IgnoredAny> = from_value(call(
        "thread/queue/list",
        json!({"threadId": id, "limit": 1}),
      )?)?;
      if !queue.data.is_empty() || queue.next.is_some() {
        return Ok(false);
      }
    }
    cursor = page.next;
    if cursor.is_none() {
      return Ok(true);
    }
  }
}

fn rpc(ws: &mut WebSocket<UnixStream>, method: &str, params: Value) -> Result<Value> {
  // One outstanding request. Ignore interleaved server notifications.
  ws.send(Message::text(
    json!({"id": 1, "method": method, "params": params}).to_string(),
  ))?;
  loop {
    if let Message::Text(text) = ws.read()? {
      let mut response: Value = serde_json::from_str(&text)?;
      if response["id"] == 1 {
        return response
          .get_mut("result")
          .map(Value::take)
          .ok_or_else(|| format!("{method} failed").into());
      }
    }
  }
}

pub fn check(pid: i32) -> Result<bool> {
  let socket = env::home_dir()
    .ok_or("missing home directory")?
    .join(".codex/app-server-control/app-server-control.sock");
  let stream = UnixStream::connect(socket)?;
  // A separately launched Codex daemon may own the CLI socket.
  if rustix::net::sockopt::socket_peercred(&stream)?
    .pid
    .as_raw_pid()
    != pid
  {
    return Ok(false);
  }
  stream.set_read_timeout(Some(Duration::from_secs(5)))?;
  stream.set_write_timeout(Some(Duration::from_secs(5)))?;
  let (mut ws, _) = tungstenite::client("ws://localhost/", stream)?;
  rpc(
    &mut ws,
    "initialize",
    json!({
      "clientInfo": {"name": "nixos_idle_update", "version": "1"},
      "capabilities": {"experimentalApi": true}
    }),
  )?;
  ws.send(Message::text(r#"{"method":"initialized"}"#))?;
  let result = idle(|method, params| rpc(&mut ws, method, params));
  ws.close(None)?;
  result
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn check_all_pages_and_hold_for_queued_or_unknown_work() {
    for (status, queued, expected) in [
      ("idle", json!([]), true),
      ("systemError", json!([]), true),
      ("idle", json!([{}]), false),
      ("active", json!([]), false),
      ("future", json!([]), false),
    ] {
      let result = idle(|method, params| {
        Ok(match method {
          "thread/loaded/list" if params["cursor"].is_null() => {
            json!({"data": [], "nextCursor": "next"})
          }
          "thread/loaded/list" => json!({"data": ["last"]}),
          "thread/read" => json!({"thread":{"status":{"type":status}}}),
          "thread/queue/list" => json!({"data": queued}),
          _ => panic!("unexpected method {method}"),
        })
      });
      assert_eq!(result.unwrap(), expected);
    }
  }

  #[test]
  fn missing_activity_data_is_an_error() {
    assert!(idle(|_, _| Ok(json!({}))).is_err());
  }
}
