//! Answering iOS's heartbeat, which every Lockdown service depends on.

use idevice::heartbeat::HeartbeatClient;
use idevice::{HeartbeatError, IdeviceError};
use std::time::Duration;

/// iOS asks every ten seconds; three missed in a row and the connection is gone.
const HEARTBEAT_TIMEOUT_SECS: u64 = 30;
/// How long to wait for the first one before starting a service anyway.
const FIRST_HEARTBEAT_WAIT: Duration = Duration::from_secs(3);

/// Answers `com.apple.mobile.heartbeat` for as long as it lives.
///
/// iOS keeps the services of a network host only while that host holds this connection and
/// answers it. Without one, a service's connection opens, finishes TLS and is closed before
/// the first reply, which reads as "peer closed connection without sending TLS close_notify".
/// The rule is per pairing record, not per connection: a heartbeat held by another program
/// with the same record hides a missing one, and *closing* any of them ends every service of
/// the record about ten seconds later. So it is kept across reconnects, not reopened with
/// each. Measured by pymobiledevice3 on iOS 27.2: "The heartbeat" in its
/// misc/understanding_idevice_protocol_layers.md.
pub(crate) struct Heartbeat {
    task: tokio::task::JoinHandle<()>,
}

impl Heartbeat {
    /// Returns once the first request has been answered, or after a short wait: an open
    /// connection is what iOS looks for, so a slow first request is no reason to give up.
    pub(crate) async fn start(mut client: HeartbeatClient) -> Result<Self, IdeviceError> {
        let (first, answered) = tokio::sync::oneshot::channel();
        let mut first = Some(first);
        let task = tokio::spawn(async move {
            loop {
                let result = Self::answer(&mut client).await;
                let ended = result.is_err();
                if let Some(first) = first.take() {
                    let _ = first.send(result);
                }
                if ended {
                    return;
                }
            }
        });
        let heartbeat = Self { task };
        match tokio::time::timeout(FIRST_HEARTBEAT_WAIT, answered).await {
            Ok(Ok(Err(e))) => Err(e),
            _ => Ok(heartbeat),
        }
    }

    async fn answer(client: &mut HeartbeatClient) -> Result<(), IdeviceError> {
        match client.get_marco(HEARTBEAT_TIMEOUT_SECS).await {
            // "SleepyTime" announces sleep; the connection is still there to be answered.
            Ok(_) | Err(IdeviceError::Heartbeat(HeartbeatError::SleepyTime)) => client.send_polo().await,
            Err(e) => Err(e),
        }
    }

    pub(crate) fn is_alive(&self) -> bool {
        !self.task.is_finished()
    }
}

impl Drop for Heartbeat {
    fn drop(&mut self) {
        self.task.abort();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use idevice::Idevice;

    fn client() -> (HeartbeatClient, Idevice) {
        let (ours, theirs) = tokio::io::duplex(64 << 10);
        let client = HeartbeatClient::new(Idevice::new(Box::new(ours), "test"));
        (client, Idevice::new(Box::new(theirs), "device"))
    }

    async fn send(device: &mut Idevice, message: plist::Dictionary) {
        let mut xml = Vec::new();
        plist::Value::Dictionary(message).to_writer_xml(&mut xml).unwrap();
        device.send_raw(&(xml.len() as u32).to_be_bytes()).await.unwrap();
        device.send_raw(&xml).await.unwrap();
    }

    async fn receive(device: &mut Idevice) -> plist::Dictionary {
        let len = device.read_raw(4).await.unwrap();
        let len = u32::from_be_bytes(len.try_into().unwrap()) as usize;
        plist::from_bytes(&device.read_raw(len).await.unwrap()).unwrap()
    }

    fn command(name: &str) -> plist::Dictionary {
        let mut message = plist::Dictionary::new();
        message.insert("Command".into(), name.into());
        if name == "Marco" {
            message.insert("Interval".into(), 10.into());
        }
        message
    }

    async fn ended(heartbeat: &Heartbeat) {
        while heartbeat.is_alive() {
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
    }

    #[tokio::test]
    async fn it_is_answered_until_the_device_closes_it() {
        let (client, mut device) = client();
        let start = tokio::spawn(Heartbeat::start(client));
        for request in ["Marco", "Marco", "SleepyTime", "Marco"] {
            send(&mut device, command(request)).await;
            assert_eq!(receive(&mut device).await, command("Polo"), "after {request}");
        }
        let heartbeat = start.await.unwrap().unwrap();
        assert!(heartbeat.is_alive());
        drop(device);
        ended(&heartbeat).await;
    }

    #[tokio::test]
    async fn closed_at_once_is_an_error() {
        let (client, device) = client();
        drop(device);
        assert!(matches!(Heartbeat::start(client).await, Err(IdeviceError::Socket(_))));
    }

    #[tokio::test(start_paused = true)]
    async fn a_silent_one_is_kept_until_three_requests_are_missed() {
        let (client, _device) = client();
        let start = tokio::time::Instant::now();
        let heartbeat = Heartbeat::start(client).await.unwrap();
        assert_eq!(start.elapsed(), FIRST_HEARTBEAT_WAIT);
        assert!(heartbeat.is_alive());
        ended(&heartbeat).await;
        assert_eq!(start.elapsed().as_secs(), HEARTBEAT_TIMEOUT_SECS);
    }
}
