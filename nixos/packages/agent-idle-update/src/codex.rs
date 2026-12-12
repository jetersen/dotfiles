use anyhow::{Context, Result};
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
struct ThreadRead {
  thread: Thread,
}

#[derive(Deserialize)]
struct Thread {
  status: Status,
}

#[derive(Deserialize)]
struct Response {
  id: Option<Value>,
  result: Option<Value>,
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
    let page: Page<String> = from_value(call("thread/loaded/list", json!({"cursor": cursor}))?)
      .context("invalid thread/loaded/list response")?;
    for id in page.data {
      let read: ThreadRead = from_value(call(
        "thread/read",
        json!({"threadId": id, "includeTurns": false}),
      )?)
      .context("invalid thread/read response")?;
      if matches!(read.thread.status, Status::Busy) {
        return Ok(false);
      }
      let queue: Page<serde::de::IgnoredAny> = from_value(call(
        "thread/queue/list",
        json!({"threadId": id, "limit": 1}),
      )?)
      .context("invalid thread/queue/list response")?;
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
      let response: Response = serde_json::from_str(&text)?;
      if response.id.as_ref().and_then(Value::as_u64) == Some(1) {
        return response
          .result
          .with_context(|| format!("Codex {method} failed"));
      }
    }
  }
}

pub fn check(pid: i32) -> Result<bool> {
  let socket = env::home_dir()
    .context("missing home directory")?
    .join(".codex/app-server-control/app-server-control.sock");
  let stream = UnixStream::connect(socket).context("connecting to the Codex control socket")?;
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
  let idle = idle(|method, params| rpc(&mut ws, method, params))?;
  ws.close(None)?;
  Ok(idle)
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
    let result = idle(|method, _| {
      Ok(match method {
        "thread/loaded/list" => json!({"data": ["test"]}),
        "thread/read" => json!({"thread": "unexpected"}),
        _ => unreachable!(),
      })
    });
    assert!(result.is_err());
  }
}
