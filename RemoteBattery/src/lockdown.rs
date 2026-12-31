//! diagnostics_relay over a classic Lockdown record.

use crate::error::{Error, Result, Route, Steps};
use crate::heartbeat::Heartbeat;
use crate::loopback::LoopbackTcpProvider;
use crate::session::{HOST_NAME, OPEN_TIMEOUT, READ_TIMEOUT, TCP_CONNECT_TIMEOUT, read_registry};
use idevice::diagnostics_relay::DiagnosticsRelayClient;
use idevice::heartbeat::HeartbeatClient;
use idevice::lockdown::LockdownClient;
use idevice::pairing_file::PairingFile;
use idevice::{Idevice, IdeviceService};

pub(crate) struct Lockdown {
    provider: LoopbackTcpProvider,
    pairing: PairingFile,
    diag: Option<DiagnosticsRelayClient>,
    /// Apart from `diag`, and outlives it: see `Heartbeat` on what closing one does.
    heartbeat: Option<Heartbeat>,
}

impl Lockdown {
    /// Swift supplies the phone's own Wi-Fi address, never a saved Remote Pairing gateway.
    /// The IPv4-mapped loopback route (see `LoopbackTcpProvider`) needs an IPv4 address.
    pub(crate) fn new(address: &str, pairing: PairingFile) -> Result<Self> {
        let device_ip =
            address.parse().map_err(|_| Error::new("Lockdown requires the device's IPv4 Wi-Fi address"))?;
        Ok(Self { provider: LoopbackTcpProvider { device_ip }, pairing, diag: None, heartbeat: None })
    }

    pub(crate) async fn open(&mut self) -> Result<()> {
        self.diag = Some(self.connect().await?);
        Ok(())
    }

    /// Reads, and reads again when what failed was left from earlier: first the service
    /// connection, which iOS closes when any heartbeat of this record does, then the
    /// heartbeat, which a suspended app cannot answer. Only a failure with both of them new
    /// is reported.
    ///
    /// Each attempt has its own time. With one deadline over all of them, a read interrupted by
    /// a suspension came back after it had passed, and the attempts that would have repaired the
    /// connection were cut off before they dialled.
    pub(crate) async fn read(&mut self) -> Result<plist::Dictionary> {
        loop {
            let retry = after_failure(self.diag.is_some(), self.has_live_heartbeat());
            match (self.read_once().await, retry) {
                (Ok(registry), _) => return Ok(registry),
                (Err(_), Retry::Reconnect) => {}
                (Err(_), Retry::RestartHeartbeat) => self.heartbeat = None,
                (Err(error), Retry::Report) => return Err(error),
            }
        }
    }

    pub(crate) fn close(&mut self) {
        self.diag = None;
        self.heartbeat = None;
    }

    /// One attempt. The connection is dropped when it fails; the heartbeat is not.
    async fn read_once(&mut self) -> Result<plist::Dictionary> {
        let mut diag = match self.diag.take() {
            Some(diag) => diag,
            None => self.connect().await?,
        };
        let steps = Steps::new(Route::Direct, READ_TIMEOUT);
        let registry = steps.run("IORegistry request", read_registry(&mut diag)).await?;
        self.diag = Some(diag);
        Ok(registry)
    }

    // Follow idevice's IdeviceService::connect sequence, keeping the failing stage.
    // A denied TCP connection tells us nothing about the validity of the pairing.
    async fn connect(&mut self) -> Result<DiagnosticsRelayClient> {
        let steps = Steps::new(Route::Direct, OPEN_TIMEOUT);
        let mut lockdown =
            LockdownClient::new(self.dial("Lockdown TCP", LockdownClient::LOCKDOWND_PORT, steps).await?);
        let legacy = steps.run("Lockdown StartSession", lockdown.start_session(&self.pairing)).await?;
        // Before any other service: iOS closes one that is started without it.
        if !self.has_live_heartbeat() {
            let device =
                self.start_service::<HeartbeatClient>("heartbeat", &mut lockdown, legacy, steps).await?;
            let heartbeat = Heartbeat::start(HeartbeatClient::new(device));
            self.heartbeat = Some(steps.run("heartbeat", heartbeat).await?);
        }
        let device =
            self.start_service::<DiagnosticsRelayClient>("diagnostics_relay", &mut lockdown, legacy, steps).await?;
        Ok(DiagnosticsRelayClient::new(device))
    }

    /// Starts one service and connects to it. `name` is only for the error.
    async fn start_service<S: IdeviceService>(
        &self,
        name: &str,
        lockdown: &mut LockdownClient,
        legacy: bool,
        steps: Steps,
    ) -> Result<Idevice> {
        let started = lockdown.start_service(S::service_name());
        let (port, ssl) = steps.run(&format!("{name} StartService"), started).await?;
        let mut device = self.dial(&format!("{name} TCP"), port, steps).await?;
        if ssl {
            steps.run(&format!("{name} TLS"), device.start_session(&self.pairing, legacy)).await?;
        }
        Ok(device)
    }

    async fn dial(&self, stage: &str, port: u16, steps: Steps) -> Result<Idevice> {
        let stream = steps.within(TCP_CONNECT_TIMEOUT).run(stage, self.provider.dial(port)).await?;
        Ok(Idevice::new(Box::new(stream), HOST_NAME))
    }

    fn has_live_heartbeat(&self) -> bool {
        self.heartbeat.as_ref().is_some_and(Heartbeat::is_alive)
    }
}

/// What to do about a failed read.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Retry {
    Reconnect,
    RestartHeartbeat,
    Report,
}

/// Decided by what the read started with, since only something kept from earlier can be the
/// stale part.
fn after_failure(kept_connection: bool, kept_heartbeat: bool) -> Retry {
    match (kept_connection, kept_heartbeat) {
        (true, _) => Retry::Reconnect,
        (false, true) => Retry::RestartHeartbeat,
        (false, false) => Retry::Report,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_failure_with_nothing_kept_is_reported() {
        for (kept_connection, kept_heartbeat, retry) in [
            (true, true, Retry::Reconnect),
            (true, false, Retry::Reconnect),
            (false, true, Retry::RestartHeartbeat),
            (false, false, Retry::Report),
        ] {
            assert_eq!(after_failure(kept_connection, kept_heartbeat), retry, "{kept_connection} {kept_heartbeat}");
        }
    }
}
