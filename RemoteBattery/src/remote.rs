//! diagnostics_relay over Remote Pairing, through a loopback.

use crate::error::{Result, Route, Steps};
use crate::session::{HOST_NAME, OPEN_TIMEOUT, READ_TIMEOUT, TCP_CONNECT_TIMEOUT, read_registry};
use idevice::RsdService;
use idevice::diagnostics_relay::DiagnosticsRelayClient;
use idevice::remote_pairing::{
    RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
};
use idevice::rsd::RsdHandshake;
use idevice::tcp::adapter::Adapter;
use idevice::tcp::handle::AdapterHandle;
use std::io;
use std::net::{AddrParseError, IpAddr, SocketAddr, ToSocketAddrs};
use std::time::Duration;
use tokio::net::TcpStream;
use tokio::time::timeout;

/// How long to wait for the tunnel to be gone. It only bounds one whose other end has stopped
/// reading.
const CLOSE_TIMEOUT: Duration = Duration::from_secs(1);

pub(crate) struct Remote {
    endpoint: String,
    pairing: RpPairingFile,
    link: Option<Link>,
}

/// Everything that has to stay alive for the diagnostics_relay connection to keep working.
/// Field order is drop order: the service socket goes first, the RP control channel last.
struct Link {
    diag: DiagnosticsRelayClient,
    adapter: AdapterHandle,
    _rpc: RemotePairingClient<RpPairingSocket<TcpStream>>,
}

impl Remote {
    pub(crate) fn new(endpoint: String, pairing: RpPairingFile) -> Self {
        Self { endpoint, pairing, link: None }
    }

    pub(crate) async fn open(&mut self) -> Result<()> {
        self.link = Some(connect(&self.endpoint, &self.pairing).await?);
        Ok(())
    }

    /// One attempt: what to do about a failure is left to the app, which picks a loopback
    /// again.
    pub(crate) async fn read(&mut self) -> Result<plist::Dictionary> {
        let mut link = match self.link.take() {
            Some(link) => link,
            None => connect(&self.endpoint, &self.pairing).await?,
        };
        let steps = Steps::new(Route::Answered, READ_TIMEOUT);
        let result = steps.run("IORegistry request", read_registry(&mut link.diag)).await;
        match result {
            Ok(_) => self.link = Some(link),
            Err(_) => link.close().await,
        }
        result
    }

    pub(crate) async fn close(&mut self) {
        if let Some(link) = self.link.take() {
            link.close().await;
        }
    }
}

impl Link {
    /// Closes the service, then the tunnel, then the control channel.
    async fn close(self) {
        let Self { diag, adapter, _rpc: rpc } = self;
        drop(diag);
        end_tunnel(adapter).await;
        drop(rpc);
    }
}

/// Returns when the tunnel is gone. `close` only queues that request, behind the FINs of the
/// streams dropped before it, for the adapter's own task, which a runtime that ends now would
/// drop with all of them unserved. A request queued behind it is refused once the task has
/// ended.
async fn end_tunnel(mut adapter: AdapterHandle) {
    let _ = adapter.close().await;
    let _ = timeout(CLOSE_TIMEOUT, adapter.bind_udp(0)).await;
}

async fn connect(endpoint: &str, pairing: &RpPairingFile) -> Result<Link> {
    // The loopback can be to blame for a connection until something has answered on it. The
    // tunnel is a second connection, to another port, so there the question is open again.
    let unanswered = Steps::new(Route::Loopback, OPEN_TIMEOUT);
    let answered = Steps { route: Route::Answered, ..unanswered };

    let dial = async {
        let stream = TcpStream::connect(&resolve(endpoint.to_string()).await?[..]).await?;
        let peer = stream.peer_addr()?;
        Ok::<_, io::Error>((stream, peer))
    };
    let (stream, mut peer) = unanswered.within(TCP_CONNECT_TIMEOUT).run("TCP connect", dial).await?;
    let _ = stream.set_nodelay(true);
    let mut rpc = RemotePairingClient::new(RpPairingSocket::new(stream), HOST_NAME);
    unanswered.run("RP handshake", rpc.attempt_pair_verify()).await?;
    // validate_pairing is pair-verify with the stored identity. Never fall back to pair-setup.
    let mut pairing = pairing.clone();
    answered.run("RP pair-verify", rpc.validate_pairing(&mut pairing)).await?;
    let port = answered.run("RP tunnel listener", rpc.create_tcp_listener()).await?;

    // The dynamic tunnel port is reached on the same peer address the first connection
    // resolved to, only the port changes: through a gateway that address is the gateway's fake
    // IP, so the tunnel goes through the gateway too.
    peer.set_port(port);
    let stream = unanswered.run("tunnel TCP connect", TcpStream::connect(peer)).await?;
    let _ = stream.set_nodelay(true);
    let tunnel =
        unanswered.run("TLS-PSK tunnel", connect_tls_psk_tunnel_native(stream, rpc.encryption_key())).await?;
    let info = &tunnel.info;
    let addresses = async {
        Ok::<_, AddrParseError>((info.client_address.parse::<IpAddr>()?, info.server_address.parse::<IpAddr>()?))
    };
    let (client, server) = answered.run("tunnel addresses", addresses).await?;
    let (mtu, rsd_port) = (info.mtu as usize, info.server_rsd_port);
    let mut adapter = Adapter::new(Box::new(tunnel.into_inner()), client, server);
    adapter.set_mss(mtu.saturating_sub(60));
    let mut adapter = adapter.to_async_handle();
    let stream = answered.run("RSD connect", adapter.connect(rsd_port)).await?;
    let mut rsd = answered.run("RSD handshake", RsdHandshake::new(stream)).await?;
    let diag = answered
        .run("diagnostics_relay connect", DiagnosticsRelayClient::connect_rsd(&mut adapter, &mut rsd))
        .await?;
    Ok(Link { diag, adapter, _rpc: rpc })
}

/// Looks a name up on a thread of its own. tokio's lookup runs on its blocking pool, and a
/// runtime waits for that pool when it is dropped, so a DNS server that does not answer held
/// up the caller long after the timeout here had passed. This thread is left behind instead,
/// until the system's resolver gives up.
pub(crate) async fn resolve(target: impl ToSocketAddrs + Send + 'static) -> io::Result<Vec<SocketAddr>> {
    let (answer, answered) = tokio::sync::oneshot::channel();
    std::thread::Builder::new().name("mwrp-resolve".into()).spawn(move || {
        let _ = answer.send(target.to_socket_addrs().map(Iterator::collect));
    })?;
    answered.await.unwrap_or_else(|_| Err(io::Error::other("the lookup ended without an answer")))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::{Error, Kind};
    use crate::testing::{listener, remote_record};
    use std::io::{Read, Write};
    use std::sync::mpsc;
    use tokio::io::AsyncReadExt;

    /// Connects to a listener that takes one connection and does `serve` with it.
    async fn connect_to(serve: impl FnOnce(std::net::TcpStream) + Send + 'static) -> Error {
        let listener = listener();
        let endpoint = listener.local_addr().unwrap().to_string();
        std::thread::spawn(move || serve(listener.accept().unwrap().0));
        let pairing = RpPairingFile::from_bytes(&remote_record()).unwrap();
        connect(&endpoint, &pairing).await.err().expect("no device here")
    }

    fn read_frame(stream: &mut std::net::TcpStream) {
        let mut head = [0; 11];
        stream.read_exact(&mut head).unwrap();
        let len = u16::from_be_bytes([head[9], head[10]]) as usize;
        stream.read_exact(&mut vec![0; len]).unwrap();
    }

    /// What a proxy's TUN does with a connection its rules reject.
    #[tokio::test]
    async fn a_connection_closed_before_the_first_answer_is_blamed_on_the_loopback() {
        let error = connect_to(|mut stream| read_frame(&mut stream)).await;
        assert_eq!(error.kind, Kind::NoLoopback);
        assert!(error.to_string().starts_with("RP handshake: early eof (Remote Pairing needs"), "{error}");
    }

    #[tokio::test]
    async fn a_connection_closed_after_the_first_answer_is_not() {
        let error = connect_to(|mut stream| {
            read_frame(&mut stream);
            let answer = br#"{"message":{"plain":{"_0":{"response":{"_1":{"handshake":{"_0":{}}}}}}}}"#;
            stream.write_all(b"RPPairing").unwrap();
            stream.write_all(&(answer.len() as u16).to_be_bytes()).unwrap();
            stream.write_all(answer).unwrap();
            read_frame(&mut stream);
        })
        .await;
        assert_eq!(error.to_string(), "RP pair-verify: early eof");
    }

    #[tokio::test]
    async fn the_tunnel_is_gone_when_the_close_returns() {
        let (ours, mut theirs) = tokio::io::duplex(64);
        let [client, server] = ["fd00::1", "fd00::2"].map(|ip| ip.parse().unwrap());
        end_tunnel(Adapter::new(Box::new(ours), client, server).to_async_handle()).await;
        // Asked once and not waited for, which would give the adapter's task its turn.
        let mut rest = [0; 1];
        tokio::select! {
            biased;
            end = theirs.read(&mut rest) => assert_eq!(end.unwrap(), 0),
            _ = std::future::ready(()) => panic!("the tunnel is still open"),
        }
    }

    /// A name whose lookup waits until the test is over.
    struct Stalled(mpsc::Receiver<()>);

    impl ToSocketAddrs for Stalled {
        type Iter = std::vec::IntoIter<SocketAddr>;
        fn to_socket_addrs(&self) -> io::Result<Self::Iter> {
            let _ = self.0.recv();
            Ok(Vec::new().into_iter())
        }
    }

    #[test]
    fn a_stalled_lookup_holds_up_neither_the_caller_nor_the_runtime() {
        let (finish, stalled) = mpsc::channel();
        let (done, is_done) = mpsc::channel();
        std::thread::spawn(move || {
            let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
            let result = rt.block_on(async { timeout(Duration::from_millis(10), resolve(Stalled(stalled))).await });
            drop(rt);
            done.send(result.is_err()).unwrap();
        });
        // Long only for a busy machine: with the lookup in the way this would never come.
        assert!(is_done.recv_timeout(Duration::from_secs(60)).unwrap());
        drop(finish);
    }

    #[tokio::test]
    async fn addresses_need_no_lookup_to_resolve() {
        let resolved = resolve("[::1]:49152".to_string()).await.unwrap();
        assert_eq!(resolved, ["[::1]:49152".parse().unwrap()]);
        assert_eq!(resolve("49152".to_string()).await.unwrap_err().kind(), io::ErrorKind::InvalidInput);
    }
}
