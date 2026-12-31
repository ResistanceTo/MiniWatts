//! What the C API hands out: one transport, and the thread its connection lives on.

use crate::error::{Error, Result};
use crate::lockdown::Lockdown;
use crate::pairing::Pairing;
use crate::remote::Remote;
use idevice::IdeviceError;
use idevice::diagnostics_relay::DiagnosticsRelayClient;
use std::sync::Arc;
use std::time::Duration;
use tokio::runtime::Runtime;
use tokio::sync::Mutex;

/// What this host calls itself in lockdown requests and to Remote Pairing.
pub(crate) const HOST_NAME: &str = "miniwatts-rp";

pub(crate) const OPEN_TIMEOUT: Duration = Duration::from_secs(20);
pub(crate) const READ_TIMEOUT: Duration = Duration::from_secs(10);
/// The first TCP connect alone. A loopback that is down usually fails at once (DNS without
/// a record, a RST); this only bounds one that swallows the SYN, so the next candidate is
/// tried without waiting for the whole `OPEN_TIMEOUT`.
pub(crate) const TCP_CONNECT_TIMEOUT: Duration = Duration::from_secs(4);

#[allow(clippy::large_enum_variant, reason = "there is one of these at a time")]
enum Transport {
    Lockdown(Lockdown),
    Remote(Remote),
}

impl Transport {
    fn new(endpoint: &str, pairing: Pairing) -> Result<Self> {
        Ok(match pairing {
            Pairing::Lockdown(pairing) => Self::Lockdown(Lockdown::new(endpoint, pairing)?),
            Pairing::Remote(pairing) => Self::Remote(Remote::new(endpoint.into(), pairing)),
        })
    }

    async fn open(&mut self) -> Result<()> {
        match self {
            Self::Lockdown(lockdown) => lockdown.open().await,
            Self::Remote(remote) => remote.open().await,
        }
    }

    async fn read(&mut self) -> Result<plist::Dictionary> {
        match self {
            Self::Lockdown(lockdown) => lockdown.read().await,
            Self::Remote(remote) => remote.read().await,
        }
    }

    async fn close(&mut self) {
        match self {
            Self::Lockdown(lockdown) => lockdown.close(),
            Self::Remote(remote) => remote.close().await,
        }
    }
}

pub(crate) async fn read_registry(
    diag: &mut DiagnosticsRelayClient,
) -> std::result::Result<plist::Dictionary, IdeviceError> {
    match diag.ioregistry(None, None, Some("IOPMPowerSource")).await? {
        Some(registry) if !registry.is_empty() => Ok(registry),
        _ => Err(IdeviceError::UnexpectedResponse("IOPMPowerSource came back empty".into())),
    }
}

pub struct Session {
    rt: Runtime,
    /// Behind a mutex to be lent to the worker, not because two calls may meet: work that
    /// panics leaves it here without the connection it was using, and the next read reconnects.
    transport: Arc<Mutex<Transport>>,
}

impl Session {
    /// Connects before it returns.
    pub(crate) fn open(endpoint: &str, pairing: Pairing) -> Result<Self> {
        let transport = Arc::new(Mutex::new(Transport::new(endpoint, pairing)?));
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(1)
            .thread_name("mwrp-tokio")
            // The connect future (RP + TLS-PSK + jktcp + RSD) is large. Everything runs on
            // this worker, never on the caller: an iOS secondary thread has a 512 KB stack
            // and overflowed in block_on (EXC_BAD_ACCESS on the stack guard).
            .thread_stack_size(8 << 20)
            .enable_all()
            .build()
            .map_err(|e| Error::new(format!("tokio runtime: {e}")))?;
        let session = Self { rt, transport };
        let transport = session.transport.clone();
        session.on_worker(async move { Box::pin(transport.lock().await.open()).await })??;
        Ok(session)
    }

    /// `IOPMPowerSource` as an XML plist.
    pub(crate) fn read(&self) -> Result<Vec<u8>> {
        let transport = self.transport.clone();
        let registry = self.on_worker(async move { Box::pin(transport.lock().await.read()).await })??;
        let mut xml = Vec::new();
        plist::Value::Dictionary(registry)
            .to_writer_xml(&mut xml)
            .map_err(|e| Error::new(format!("plist encode: {e}")))?;
        Ok(xml)
    }

    /// Runs `work` on the worker thread and waits for it. Large futures go in boxed, so that
    /// they are never on the caller's stack.
    fn on_worker<T: Send + 'static>(&self, work: impl Future<Output = T> + Send + 'static) -> Result<T> {
        self.rt.block_on(self.rt.spawn(work)).map_err(|e| Error::new(format!("internal error: {e}")))
    }
}

impl Drop for Session {
    /// Closes on the worker, where dropping a stream can still send its FIN. The runtime goes
    /// after that, and has nothing to wait for: name lookups are kept off it (see `resolve`).
    fn drop(&mut self) {
        let transport = self.transport.clone();
        let _ = self.on_worker(async move { transport.lock().await.close().await });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::{Kind, Route, Steps};
    use crate::testing::{encoded, lockdown_record, remote_record};
    use tokio::io::AsyncReadExt;

    #[test]
    fn lockdown_never_uses_a_remote_pairing_endpoint() {
        // Synthetic parser inputs only. No socket is opened.
        let transport = |endpoint: &str| {
            Transport::new(endpoint, Pairing::parse(&encoded(&lockdown_record())).unwrap())
        };
        assert!(matches!(transport("192.0.2.1"), Ok(Transport::Lockdown(_))));
        // The IPv4-mapped loopback route needs an IPv4 address; IPv6 and host:port are refused.
        for endpoint in ["2001:db8::1", "gateway.invalid", "192.0.2.1:1234"] {
            let error = transport(endpoint).err().expect(endpoint);
            assert_eq!(error.to_string(), "Lockdown requires the device's IPv4 Wi-Fi address");
        }
        let remote = Transport::new("gateway.invalid:1234", Pairing::parse(&remote_record()).unwrap());
        assert!(matches!(remote, Ok(Transport::Remote(_))));
    }

    /// iOS closing a service connection that had opened, seen from the next read.
    #[tokio::test]
    async fn a_closed_service_connection_says_how_it_closed() {
        let (ours, mut theirs) = tokio::io::duplex(64 << 10);
        let mut diag = DiagnosticsRelayClient::new(idevice::Idevice::new(Box::new(ours), "test"));
        tokio::spawn(async move {
            let len = theirs.read_u32().await.unwrap() as usize;
            theirs.read_exact(&mut vec![0; len]).await.unwrap();
            // Dropped here: the request arrived and nothing answers it.
        });
        let steps = Steps::new(Route::Direct, Duration::from_secs(60));
        let error = steps.run("IORegistry request", read_registry(&mut diag)).await.unwrap_err();
        assert_eq!(error.kind, Kind::Other);
        assert_eq!(error.to_string(), "IORegistry request: early eof");
    }

    /// The transport survives work that panics, and the panic is reported.
    #[test]
    fn a_panic_on_the_worker_is_an_error() {
        let transport = Transport::new("127.0.0.1:1", Pairing::parse(&remote_record()).unwrap()).unwrap();
        let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(1).enable_all().build().unwrap();
        let session = Session { rt, transport: Arc::new(Mutex::new(transport)) };
        let held = session.transport.clone();
        let panicked: Result<()> = session.on_worker(async move {
            let _held = held.lock().await;
            panic!("on purpose");
        });
        let error = panicked.unwrap_err().to_string();
        assert!(error.starts_with("internal error: ") && error.contains("on purpose"), "{error}");
        let error = session.read().unwrap_err().to_string();
        assert!(error.starts_with("TCP connect: Connection refused"), "{error}");
    }
}
