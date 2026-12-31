use anyhow::{Result, bail, ensure};
use rumqttc::{
  Outgoing, Transport,
  v5::{
    Client, Event, Incoming, MqttOptions,
    mqttbytes::{
      QoS,
      v5::{ConnectReturnCode, PubAckReason},
    },
  },
};
use std::time::{Duration, Instant};

pub fn notify() -> Result<()> {
  let hosts = super::mqtt_hosts()?;
  if hosts.is_empty() {
    println!("No MQTT-enabled hosts configured; skipping notification.");
    return Ok(());
  }
  let id = format!("nixos-ci-{}", uuid::Uuid::new_v4().simple());
  let mut options = MqttOptions::new(id, "wss://mqtt.jetersen.dev:443/socket", 443);
  options
    .set_credentials("nixos-deploy-ci", std::env::var("MQTT_NOTIFY_PASSWORD")?)
    .set_transport(Transport::wss_with_default_config())
    .set_keep_alive(Duration::from_secs(30));
  publish(options, &hosts)
}

fn publish(options: MqttOptions, hosts: &[String]) -> Result<()> {
  let (client, mut connection) = Client::new(options, 4);
  let limit = Duration::from_secs(20);
  let mut next = |duration| {
    connection
      .recv_timeout(duration)
      .map_err(|e| anyhow::anyhow!("MQTT: {e:?}"))
  };
  ensure!(
    matches!(next(limit)??,Event::Incoming(Incoming::ConnAck(ack)) if ack.code==ConnectReturnCode::Success),
    "MQTT connection rejected"
  );
  for host in hosts {
    client.publish(
      format!("{host}/button/update/command"),
      QoS::AtLeastOnce,
      false,
      "PRESS",
    )?;
    let deadline = Instant::now() + limit;
    let mut sent = None;
    loop {
      match next(deadline.saturating_duration_since(Instant::now()))?? {
        Event::Outgoing(Outgoing::Publish(id)) => sent = Some(id),
        Event::Incoming(Incoming::PubAck(ack)) => {
          ensure!(
            sent == Some(ack.pkid)
              && matches!(
                ack.reason,
                PubAckReason::Success | PubAckReason::NoMatchingSubscribers
              ),
            "Broker rejected {host} hint: {:?}",
            ack.reason
          );
          println!("MQTT broker acknowledged the {host} deployment hint.");
          break;
        }
        Event::Incoming(Incoming::Disconnect(_)) => bail!("Broker disconnected"),
        _ => {}
      }
      ensure!(Instant::now() < deadline, "No acknowledgement for {host}");
    }
  }
  client.disconnect()?;
  next(limit)??;
  Ok(())
}

#[test]
fn requires_each_broker_ack() -> Result<()> {
  use std::{
    io::{Read, Write},
    net::TcpListener,
    thread,
  };
  // Exercise the real MQTT v5 encoder/decoder against a loopback broker.
  for reject in [false, true] {
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let options = MqttOptions::new("test", "127.0.0.1", listener.local_addr()?.port());
    let broker = thread::spawn(move || {
      let (mut socket, _) = listener.accept().unwrap();
      socket
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
      let packet = |socket: &mut std::net::TcpStream, kind| {
        let mut header = [0; 2];
        socket.read_exact(&mut header).unwrap();
        assert_eq!(header[0], kind);
        let mut data = vec![0; header[1] as usize];
        socket.read_exact(&mut data).unwrap();
        data
      };
      packet(&mut socket, 0x10);
      socket.write_all(&[0x20, 3, 0, 0, 0]).unwrap();
      for host in ["framework", "rocket"] {
        let data = packet(&mut socket, 0x32);
        let topic = format!("{host}/button/update/command");
        let end = topic.len() + 2;
        assert_eq!(&data[2..end], topic.as_bytes());
        assert_eq!(&data[end + 3..], b"PRESS");
        let reason = if reject && host == "rocket" { 0x87 } else { 0 };
        socket
          .write_all(&[0x40, 4, data[end], data[end + 1], reason, 0])
          .unwrap();
      }
      if !reject {
        packet(&mut socket, 0xe0);
      }
    });
    let hosts = vec!["framework".to_owned(), "rocket".to_owned()];
    let outcome = publish(options, &hosts);
    broker.join().unwrap();
    assert_eq!(outcome.is_err(), reject, "{outcome:?}");
  }
  Ok(())
}
