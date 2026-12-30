//! MiniWatts paired battery reader.
//!
//! Connects back to the device using either a classic Lockdown record over the device's
//! own Wi-Fi address, or Remote Pairing over RSD. Both open diagnostics_relay and ask it
//! for the `IOPMPowerSource` registry entry. Inside the app sandbox that entry carries two
//! keys; through diagnostics_relay it carries the full set (raw mAh, voltage, current…).
//!
//! The Lockdown path needs no VPN. A plain connect to the phone's own lockdownd port is
//! blocked by the app sandbox, so `LoopbackTcpProvider` reaches it over lo0 with an
//! IPv4-mapped destination (see its doc comment); the whole session rides that path.
//!
//! The device refuses a Remote Pairing connection from itself, so the endpoint has to be a
//! loopback that brings the connection back to the phone from another address: a VPN/proxy
//! app routing it out and back in (Surge iOS's WireGuard loopback module, `10.7.0.1`), or a
//! gateway on the LAN forwarding to the phone (Surge Mac, `rp.loop`). Which one is live is
//! the caller's choice (`RemoteBattery.swift` tries them in turn). The listener's port is
//! assigned by the system and changes with updates; `mwrp_discover` finds it (see *Port
//! discovery* below), and a session connects to the endpoint it is given. The dynamic tunnel port is reached on the same peer address the
//! first connection resolved to, only the port changes — through a gateway that address is
//! the gateway's fake IP, so the tunnel goes through the gateway too.
//!
//! The C API is blocking: every session owns a private tokio runtime and every call
//! `block_on`s it. A session keeps the tunnel and the diagnostics_relay client between
//! reads; when a read fails the connection is dropped and the next read reconnects. Over
//! Lockdown it also answers iOS's heartbeat, which its services depend on (see `Heartbeat`).
//!
//! Only existing pairings are used. A rejected record is an error, never a pairing prompt.

use idevice::diagnostics_relay::DiagnosticsRelayClient;
use idevice::heartbeat::HeartbeatClient;
use idevice::pairing_file::PairingFile;
use idevice::lockdown::LockdownClient;
use idevice::provider::IdeviceProvider;
use idevice::remote_pairing::{
    RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
};
use idevice::{HeartbeatError, IdeviceError, IdeviceService, RsdService};
use std::ffi::{CStr, CString, c_char, c_int};
use std::net::Ipv4Addr;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Arc;
use std::time::Duration;

const HOST_NAME: &str = "miniwatts-rp";
const OPEN_TIMEOUT: Duration = Duration::from_secs(20);
const READ_TIMEOUT: Duration = Duration::from_secs(10);
/// The first TCP connect alone. A loopback that is down usually fails at once (DNS without
/// a record, a RST); this only bounds one that swallows the SYN, so the next candidate is
/// tried without waiting for the whole `OPEN_TIMEOUT`.
const TCP_CONNECT_TIMEOUT: Duration = Duration::from_secs(4);

/// iOS asks every ten seconds; three missed in a row and the connection is gone.
const HEARTBEAT_TIMEOUT_SECS: u64 = 30;
/// How long to wait for the first one before starting a service anyway.
const FIRST_HEARTBEAT_WAIT: Duration = Duration::from_secs(3);

type Res<T> = Result<T, String>;

/// Everything that has to stay alive for the diagnostics_relay connection to keep working.
/// Field order is drop order: the service socket goes first, the RP control channel last.
struct Conn {
    diag: DiagnosticsRelayClient,
    tunnel: Option<RemoteTunnel>,
}

struct RemoteTunnel {
    adapter: idevice::tcp::handle::AdapterHandle,
    _rpc: RemotePairingClient<RpPairingSocket<tokio::net::TcpStream>>,
}

enum Pairing {
    Remote(RpPairingFile),
    Lockdown(PairingFile),
}

impl Pairing {
    // Use the same parsers at import and session open. Never surface parser output
    // (which may contain input data) or send one kind of record over the other route.
    fn parse(bytes: &[u8]) -> Res<Self> {
        let invalid = || "Invalid or incomplete pairing file".to_string();
        if bytes.is_empty() || bytes.len() > 256 * 1024 {
            return Err(invalid());
        }
        let dict: plist::Dictionary = plist::from_bytes(bytes).map_err(|_| invalid())?;
        match (dict.contains_key("identifier"), dict.contains_key("HostID")) {
            (true, false) => {
                let pf = RpPairingFile::from_bytes(bytes).map_err(|_| invalid())?;
                if pf.identifier.trim().is_empty() {
                    return Err(invalid());
                }
                Ok(Self::Remote(pf))
            }
            (false, true) => {
                let pf = PairingFile::from_bytes(bytes).map_err(|_| invalid())?;
                if pf.host_id.trim().is_empty()
                    || pf.system_buid.trim().is_empty()
                    || pf.host_private_key.is_empty()
                    || pf.host_certificate.is_empty()
                    || pf.device_certificate.is_empty()
                    || pf.root_certificate.is_empty()
                    || pf.root_private_key.is_empty()
                {
                    return Err(invalid());
                }
                Ok(Self::Lockdown(pf))
            }
            _ => Err(invalid()),
        }
    }
}

enum Target {
    Remote(String, RpPairingFile),
    Lockdown(LoopbackTcpProvider),
}

#[derive(Debug)]
struct OpenError {
    message: String,
    denied: bool,
}

impl From<String> for OpenError {
    fn from(message: String) -> Self {
        Self { message, denied: false }
    }
}

impl Target {
    fn new(endpoint: String, pairing: Pairing) -> Res<Self> {
        match pairing {
            Pairing::Remote(pf) => Ok(Self::Remote(endpoint, pf)),
            Pairing::Lockdown(pairing_file) => {
                // Swift supplies the phone's own Wi-Fi address, never a saved RP gateway. The
                // IPv4-mapped loopback route (see `LoopbackTcpProvider`) needs an IPv4 address.
                let device_ip = endpoint
                    .parse::<Ipv4Addr>()
                    .map_err(|_| "Lockdown requires the device's IPv4 Wi-Fi address".to_string())?;
                Ok(Self::Lockdown(LoopbackTcpProvider {
                    device_ip,
                    pairing_file,
                    label: HOST_NAME.into(),
                }))
            }
        }
    }

    /// `heartbeat` is one still being answered from an earlier Lockdown connection. The one
    /// returned has to live as long as the connection; Remote Pairing needs none.
    async fn connect(
        &self,
        heartbeat: Option<Heartbeat>,
    ) -> Result<(Conn, Option<Heartbeat>), OpenError> {
        match self {
            Self::Remote(endpoint, pf) => Ok((connect_remote(endpoint, pf).await?, None)),
            Self::Lockdown(provider) => {
                let (diag, heartbeat) = connect_lockdown(provider, heartbeat).await?;
                Ok((Conn { diag, tunnel: None }, Some(heartbeat)))
            }
        }
    }
}

/// A direct, VPN-free transport to this device's own `lockdownd` and the service ports it
/// hands out. A plain `connect()` to the phone's own address on lockdownd's port 62078 is
/// refused by the app sandbox (`EPERM`); this reaches it anyway with the technique the
/// public ldprobe / SideKite research describes, reimplemented here from that description:
///
/// 1. an `AF_INET6` dual-stack socket (`IPV6_V6ONLY` off) whose destination is the device's
///    own interface address written as an IPv4-mapped IPv6 address, `::ffff:a.b.c.d`;
/// 2. `IPV6_BOUND_IF = lo0`, which forces the socket onto the loopback interface and so the
///    sandbox's deny rule for the local lockdownd port does not match;
/// 3. the real interface IP, never `127.0.0.1` — lockdownd on iOS 26.4+ rejects a
///    loopback-sourced connection, and routing a real local address over lo0 presents the
///    interface address as the peer.
///
/// `connect` is used for the lockdown port and for every service port lockdown allocates, so
/// the whole session — StartService, the diagnostics_relay TLS socket, the reads — rides the
/// same loopback path.
#[derive(Debug)]
struct LoopbackTcpProvider {
    device_ip: Ipv4Addr,
    pairing_file: PairingFile,
    label: String,
}

impl IdeviceProvider for LoopbackTcpProvider {
    fn connect(
        &self,
        port: u16,
    ) -> std::pin::Pin<
        Box<dyn std::future::Future<Output = Result<idevice::Idevice, IdeviceError>> + Send>,
    > {
        let ip = self.device_ip;
        let label = self.label.clone();
        Box::pin(async move {
            // The connect is started non-blocking; wait for it to finish, then surface any error.
            let raw = loopback_connect(ip, port)?;
            let stream = tokio::net::TcpStream::from_std(raw)?;
            stream.writable().await?;
            if let Some(e) = stream.take_error()? {
                return Err(e.into());
            }
            Ok(idevice::Idevice::new(Box::new(stream), label))
        })
    }

    fn label(&self) -> &str {
        &self.label
    }

    fn get_pairing_file(
        &self,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<PairingFile, IdeviceError>> + Send>>
    {
        let pairing_file = self.pairing_file.clone();
        Box::pin(async move { Ok(pairing_file) })
    }
}

/// A failure to prepare the socket, before anything was dialled. Never of kind
/// `PermissionDenied`, whatever the errno: `lockdown_error` reads that kind as iOS refusing
/// the connection, and the app then stops retrying.
#[cfg(target_vendor = "apple")]
fn setup_error(what: &str, error: std::io::Error) -> std::io::Error {
    std::io::Error::other(format!("loopback socket setup ({what}): {error}"))
}

#[cfg(target_vendor = "apple")]
fn set_int_option(fd: c_int, level: c_int, name: c_int, value: c_int, what: &str) -> std::io::Result<()> {
    let rc = unsafe {
        libc::setsockopt(
            fd,
            level,
            name,
            &value as *const c_int as *const libc::c_void,
            std::mem::size_of::<c_int>() as libc::socklen_t,
        )
    };
    if rc == 0 { Ok(()) } else { Err(setup_error(what, std::io::Error::last_os_error())) }
}

/// Opens a non-blocking socket connecting to `device_ip:port` over the loopback interface,
/// with the IPv4-mapped-IPv6 + `IPV6_BOUND_IF=lo0` technique above. An option that cannot be
/// set is an error: without the lo0 binding this would be the plain connect the sandbox
/// refuses. `EINPROGRESS` is tolerated (the caller awaits completion); every other connect
/// error — the sandbox's `EPERM` included — surfaces at once.
#[cfg(target_vendor = "apple")]
fn loopback_connect(device_ip: Ipv4Addr, port: u16) -> std::io::Result<std::net::TcpStream> {
    use std::os::fd::FromRawFd;

    // Closes the descriptor unless `into_raw` hands it off to the TcpStream.
    struct Fd(c_int);
    impl Drop for Fd {
        fn drop(&mut self) {
            unsafe { libc::close(self.0) };
        }
    }
    impl Fd {
        fn into_raw(self) -> c_int {
            let fd = self.0;
            std::mem::forget(self);
            fd
        }
    }

    unsafe {
        let fd = libc::socket(libc::AF_INET6, libc::SOCK_STREAM, 0);
        if fd < 0 {
            return Err(setup_error("socket", std::io::Error::last_os_error()));
        }
        let fd = Fd(fd);
        let raw = fd.0;

        set_int_option(raw, libc::SOL_SOCKET, libc::SO_NOSIGPIPE, 1, "SO_NOSIGPIPE")?;
        // Dual-stack, so the IPv4-mapped destination is carried as IPv4.
        set_int_option(raw, libc::IPPROTO_IPV6, libc::IPV6_V6ONLY, 0, "IPV6_V6ONLY")?;
        // Force the socket onto lo0: this is what sidesteps the sandbox deny.
        let lo = libc::if_nametoindex(c"lo0".as_ptr());
        if lo == 0 {
            return Err(setup_error("lo0", std::io::Error::last_os_error()));
        }
        set_int_option(raw, libc::IPPROTO_IPV6, libc::IPV6_BOUND_IF, lo as c_int, "bind to lo0")?;

        // tokio needs a non-blocking socket, and a blocking connect would hold its worker.
        let flags = libc::fcntl(raw, libc::F_GETFL, 0);
        if flags < 0 || libc::fcntl(raw, libc::F_SETFL, flags | libc::O_NONBLOCK) < 0 {
            return Err(setup_error("O_NONBLOCK", std::io::Error::last_os_error()));
        }

        let mut addr: libc::sockaddr_in6 = std::mem::zeroed();
        addr.sin6_family = libc::AF_INET6 as libc::sa_family_t;
        addr.sin6_len = std::mem::size_of::<libc::sockaddr_in6>() as u8;
        addr.sin6_port = port.to_be();
        let o = device_ip.octets();
        addr.sin6_addr.s6_addr =
            [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, o[0], o[1], o[2], o[3]];

        let rc = libc::connect(
            raw,
            &addr as *const libc::sockaddr_in6 as *const libc::sockaddr,
            std::mem::size_of::<libc::sockaddr_in6>() as libc::socklen_t,
        );
        if rc != 0 {
            let err = std::io::Error::last_os_error();
            if err.raw_os_error() != Some(libc::EINPROGRESS) {
                return Err(err);
            }
        }

        Ok(std::net::TcpStream::from_raw_fd(fd.into_raw()))
    }
}

/// The Linux test binary has no sandbox, so a plain connection stands in.
#[cfg(not(target_vendor = "apple"))]
fn loopback_connect(device_ip: Ipv4Addr, port: u16) -> std::io::Result<std::net::TcpStream> {
    let stream = std::net::TcpStream::connect((device_ip, port))?;
    stream.set_nonblocking(true)?;
    Ok(stream)
}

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
struct Heartbeat {
    task: tokio::task::JoinHandle<()>,
}

impl Heartbeat {
    /// Returns once the first request has been answered, or after a short wait: an open
    /// connection is what iOS looks for, so a slow first request is no reason to give up.
    async fn start(mut client: HeartbeatClient) -> Result<Self, IdeviceError> {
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
            Ok(_) | Err(IdeviceError::Heartbeat(HeartbeatError::SleepyTime)) => {
                client.send_polo().await
            }
            Err(e) => Err(e),
        }
    }

    fn is_alive(&self) -> bool {
        !self.task.is_finished()
    }
}

impl Drop for Heartbeat {
    fn drop(&mut self) {
        self.task.abort();
    }
}

// Follow idevice's IdeviceService::connect sequence, keeping the failing stage.
// A denied TCP connection tells us nothing about the validity of the pairing.
async fn connect_lockdown(
    provider: &LoopbackTcpProvider,
    heartbeat: Option<Heartbeat>,
) -> Result<(DiagnosticsRelayClient, Heartbeat), OpenError> {
    let mut lockdown = LockdownClient::connect(provider)
        .await
        .map_err(|e| lockdown_error("Lockdown TCP", e))?;
    let legacy = lockdown.start_session(&provider.pairing_file)
        .await
        .map_err(|e| lockdown_error("Lockdown StartSession", e))?;
    // Before any other service: iOS closes one that is started without it.
    let heartbeat = match heartbeat {
        Some(heartbeat) => heartbeat,
        None => {
            let device = start_service::<HeartbeatClient>("heartbeat", &mut lockdown, provider, legacy).await?;
            Heartbeat::start(HeartbeatClient::new(device))
                .await
                .map_err(|e| lockdown_error("heartbeat", e))?
        }
    };
    let device =
        start_service::<DiagnosticsRelayClient>("diagnostics_relay", &mut lockdown, provider, legacy).await?;
    Ok((DiagnosticsRelayClient::new(device), heartbeat))
}

/// Starts one service and connects to it. `name` is only for the error.
async fn start_service<S: IdeviceService>(
    name: &str,
    lockdown: &mut LockdownClient,
    provider: &LoopbackTcpProvider,
    legacy: bool,
) -> Result<idevice::Idevice, OpenError> {
    let (port, ssl) = lockdown.start_service(S::service_name())
        .await
        .map_err(|e| lockdown_error(&format!("{name} StartService"), e))?;
    let mut device = provider.connect(port)
        .await
        .map_err(|e| lockdown_error(&format!("{name} TCP"), e))?;
    if ssl {
        device.start_session(&provider.pairing_file, legacy)
            .await
            .map_err(|e| lockdown_error(&format!("{name} TLS"), e))?;
    }
    Ok(device)
}

fn lockdown_error(stage: &str, error: IdeviceError) -> OpenError {
    let denied = matches!(&error, IdeviceError::Socket(e)
        if e.kind() == std::io::ErrorKind::PermissionDenied);
    OpenError { message: format!("{stage}: {}", reason(error)), denied }
}

/// What went wrong, in words. idevice prints every socket error as "device socket io failed"
/// and keeps the cause (an eof, a reset, a TLS alert) in the source, so take it from there.
fn reason(error: IdeviceError) -> String {
    match error {
        IdeviceError::Socket(e) => e.to_string(),
        IdeviceError::InvalidHostID => "pairing rejected (InvalidHostID)".into(),
        IdeviceError::DeviceLocked => "unlock the device and retry".into(),
        other => other.to_string(),
    }
}

#[cfg(test)]
mod pairing_tests {
    use super::*;

    #[test]
    fn remote_round_trip_keeps_the_gateway() {
        let bytes = RpPairingFile::generate("MiniWatts tests").to_bytes();
        let target = Target::new("gateway.invalid:1234".into(), Pairing::parse(&bytes).unwrap());
        assert!(matches!(target, Ok(Target::Remote(host, _)) if host == "gateway.invalid:1234"));
    }

    #[test]
    fn lockdown_never_uses_a_remote_pairing_endpoint() {
        // Synthetic parser inputs only. No socket is opened.
        let mut dict = plist::Dictionary::new();
        for key in ["DeviceCertificate", "HostCertificate", "RootCertificate",
                    "HostPrivateKey", "RootPrivateKey"] {
            dict.insert(key.to_string(), plist::Value::Data(vec![1, 2, 3]));
        }
        for key in ["HostID", "SystemBUID", "WiFiMACAddress"] {
            dict.insert(key.to_string(), plist::Value::String("test".into()));
        }
        let mut bytes = Vec::new();
        plist::to_writer_binary(&mut bytes, &dict).unwrap();
        let target = |s: &str| Target::new(s.into(), Pairing::parse(&bytes).unwrap());
        assert!(matches!(target("192.0.2.1"), Ok(Target::Lockdown(_))));
        // The IPv4-mapped loopback route needs an IPv4 address; IPv6 and host:port are refused.
        assert!(target("2001:db8::1").is_err());
        assert!(target("gateway.invalid").is_err());
        assert!(target("192.0.2.1:1234").is_err());
    }

    #[test]
    fn permission_denial_keeps_the_failed_stage_and_errno() {
        for stage in ["Lockdown TCP", "diagnostics_relay TCP"] {
            let denied = std::io::Error::from_raw_os_error(1);
            let error = lockdown_error(stage, IdeviceError::Socket(denied));
            assert!(error.denied);
            assert!(error.message.starts_with(stage));
            assert!(error.message.contains("os error 1"));
            assert!(!error.message.contains("pairing rejected"));
        }
    }

    #[cfg(target_vendor = "apple")]
    #[test]
    fn socket_setup_failures_are_not_permission_denials() {
        let failed = setup_error("bind to lo0", std::io::Error::from_raw_os_error(libc::EPERM));
        let error = lockdown_error("Lockdown TCP", IdeviceError::Socket(failed));
        assert!(!error.denied);
        assert!(error.message.contains("bind to lo0") && error.message.contains("os error 1"));
        assert!(set_int_option(-1, libc::IPPROTO_IPV6, libc::IPV6_BOUND_IF, 1, "bind to lo0").is_err());
    }

    /// The route itself, against a listener of our own on this machine. Below 49152: see
    /// CLAUDE.md on listening in macOS's ephemeral range.
    #[cfg(target_vendor = "apple")]
    #[test]
    fn the_loopback_route_reaches_an_ipv4_listener() {
        let listener = (18_000..18_100)
            .find_map(|port| std::net::TcpListener::bind((Ipv4Addr::LOCALHOST, port)).ok())
            .expect("a free port");
        let port = listener.local_addr().unwrap().port();
        let stream = loopback_connect(Ipv4Addr::LOCALHOST, port).unwrap();
        let (accepted, _) = listener.accept().unwrap();
        assert_eq!(accepted.peer_addr().unwrap().port(), stream.local_addr().unwrap().port());
    }

    /// iOS closing a service connection that had opened, seen from the next read.
    #[test]
    fn a_closed_service_connection_says_how_it_closed() {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        let message = rt.block_on(async {
            let (ours, mut theirs) = tokio::io::duplex(64 << 10);
            let device = idevice::Idevice::new(Box::new(ours), "test");
            let mut conn = Conn { diag: DiagnosticsRelayClient::new(device), tunnel: None };
            let server = async move {
                use tokio::io::AsyncReadExt;
                let len = theirs.read_u32().await.unwrap() as usize;
                theirs.read_exact(&mut vec![0; len]).await.unwrap();
                // Dropped here: the request arrived and nothing answers it.
            };
            tokio::join!(read_registry(&mut conn), server).0.unwrap_err()
        });
        assert!(message.starts_with("IORegistry request: "));
        assert!(message.contains("eof"), "{message}");
    }

    fn heartbeat_client() -> (HeartbeatClient, idevice::Idevice) {
        let (ours, theirs) = tokio::io::duplex(64 << 10);
        let client = HeartbeatClient::new(idevice::Idevice::new(Box::new(ours), "test"));
        (client, idevice::Idevice::new(Box::new(theirs), "device"))
    }

    async fn send(device: &mut idevice::Idevice, message: plist::Dictionary) {
        let mut xml = Vec::new();
        plist::Value::Dictionary(message).to_writer_xml(&mut xml).unwrap();
        device.send_raw(&(xml.len() as u32).to_be_bytes()).await.unwrap();
        device.send_raw(&xml).await.unwrap();
    }

    async fn receive(device: &mut idevice::Idevice) -> plist::Dictionary {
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

    #[test]
    fn the_heartbeat_is_answered_until_the_device_closes_it() {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        rt.block_on(async {
            let (client, mut device) = heartbeat_client();
            let start = tokio::spawn(Heartbeat::start(client));
            for request in ["Marco", "Marco", "SleepyTime", "Marco"] {
                send(&mut device, command(request)).await;
                assert_eq!(receive(&mut device).await, command("Polo"), "after {request}");
            }
            let heartbeat = start.await.unwrap().unwrap();
            assert!(heartbeat.is_alive());
            drop(device);
            while heartbeat.is_alive() {
                tokio::time::sleep(Duration::from_millis(1)).await;
            }
        });
    }

    #[test]
    fn a_heartbeat_closed_at_once_is_an_error() {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        rt.block_on(async {
            let (client, device) = heartbeat_client();
            drop(device);
            assert!(matches!(Heartbeat::start(client).await, Err(IdeviceError::Socket(_))));
        });
    }

    #[test]
    fn other_errors_are_not_permission_denials() {
        let invalid = lockdown_error("Lockdown StartSession", IdeviceError::InvalidHostID);
        assert!(!invalid.denied);
        assert!(invalid.message.contains("pairing rejected"));
        let refused = std::io::Error::from(std::io::ErrorKind::ConnectionRefused);
        assert!(!lockdown_error("Lockdown TCP", IdeviceError::Socket(refused)).denied);
        assert!(!OpenError::from("Permission denied".to_string()).denied);
    }
}

pub struct Session {
    rt: tokio::runtime::Runtime,
    target: Arc<Target>,
    conn: Option<Conn>,
    /// Lockdown only. Outlives `conn`: see `Heartbeat` on what closing one does.
    heartbeat: Option<Heartbeat>,
}

fn friendly(stage: &str, e: impl std::fmt::Display) -> String {
    let msg = e.to_string();
    let hint = if msg.contains("not been unlocked recently") || msg.contains("unlocked") {
        " (unlock the device and retry)"
    } else if is_unreachable(&msg) {
        " (no loopback brought the connection back to this phone: it needs one that returns it \
         from another address, such as Surge iOS's WireGuard loopback module or a Surge Mac gateway)"
    } else {
        ""
    };
    format!("{stage}: {msg}{hint}")
}

/// Errors that mean "nothing answered at this endpoint", as opposed to a device or pairing
/// problem. A proxy's TUN accepts every TCP connect, so a rule that rejects the loopback
/// shows up as an immediate EOF or reset in the handshake rather than a refused connect.
fn is_unreachable(msg: &str) -> bool {
    let m = msg.to_ascii_lowercase();
    [
        "connection refused", "timed out", "connection reset", "broken pipe", "eof",
        "socket closed", "lookup", "nodename", "no usable address", "not known",
        "unreachable", "no route",
    ]
    .iter()
    .any(|k| m.contains(k))
}

async fn connect_remote(endpoint: &str, pairing: &RpPairingFile) -> Res<Conn> {
    let stream = tokio::time::timeout(TCP_CONNECT_TIMEOUT, tokio::net::TcpStream::connect(endpoint))
        .await
        .map_err(|_| friendly(&format!("TCP connect {endpoint}"), "timed out"))?
        .map_err(|e| friendly(&format!("TCP connect {endpoint}"), e))?;
    let _ = stream.set_nodelay(true);
    let mut peer = stream.peer_addr().map_err(|e| friendly("peer address", e))?;
    let mut rpc = RemotePairingClient::new(RpPairingSocket::new(stream), HOST_NAME);
    rpc.attempt_pair_verify()
        .await
        .map_err(|e| friendly("RP handshake", e))?;
    // validate_pairing is pair-verify with the stored identity. Never fall back to pair-setup.
    let mut pf = pairing.clone();
    rpc.validate_pairing(&mut pf)
        .await
        .map_err(|e| friendly("RP pair-verify", e))?;
    let port = rpc
        .create_tcp_listener()
        .await
        .map_err(|e| friendly("RP tunnel listener", e))?;
    peer.set_port(port);
    let stream = tokio::net::TcpStream::connect(peer)
        .await
        .map_err(|e| friendly("tunnel TCP connect", e))?;
    let _ = stream.set_nodelay(true);
    let tunnel = connect_tls_psk_tunnel_native(stream, rpc.encryption_key())
        .await
        .map_err(|e| friendly("TLS-PSK tunnel", e))?;
    let client = tunnel
        .info
        .client_address
        .parse()
        .map_err(|e| friendly("tunnel client address", e))?;
    let server = tunnel
        .info
        .server_address
        .parse()
        .map_err(|e| friendly("tunnel server address", e))?;
    let mtu = tunnel.info.mtu as usize;
    let rsd_port = tunnel.info.server_rsd_port;
    let mut adapter =
        idevice::tcp::adapter::Adapter::new(Box::new(tunnel.into_inner()), client, server);
    adapter.set_mss(mtu.saturating_sub(60));
    let mut adapter = adapter.to_async_handle();
    let stream = adapter
        .connect(rsd_port)
        .await
        .map_err(|e| friendly("RSD connect", e))?;
    let mut rsd = idevice::rsd::RsdHandshake::new(stream)
        .await
        .map_err(|e| friendly("RSD handshake", e))?;
    let diag = DiagnosticsRelayClient::connect_rsd(&mut adapter, &mut rsd)
        .await
        .map_err(|e| friendly("diagnostics_relay connect", e))?;
    Ok(Conn { diag, tunnel: Some(RemoteTunnel { adapter, _rpc: rpc }) })
}

async fn read_registry(conn: &mut Conn) -> Res<plist::Dictionary> {
    let d = conn
        .diag
        .ioregistry(None, None, Some("IOPMPowerSource"))
        .await
        .map_err(|e| format!("IORegistry request: {}", reason(e)))?;
    match d {
        Some(d) if !d.is_empty() => Ok(d),
        _ => Err("IORegistry request: IOPMPowerSource came back empty".into()),
    }
}

impl Session {
    fn new(target: Target) -> Res<Self> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(1)
            .thread_name("mwrp-tokio")
            // The connect future (RP + TLS-PSK + jktcp + RSD) is large. Everything runs on
            // this worker, never on the caller: an iOS secondary thread has a 512 KB stack
            // and overflowed in block_on (EXC_BAD_ACCESS on the stack guard).
            .thread_stack_size(8 << 20)
            .enable_all()
            .build()
            .map_err(|e| friendly("tokio runtime", e))?;
        Ok(Self { rt, target: Arc::new(target), conn: None, heartbeat: None })
    }

    fn ensure_connected(&mut self) -> Result<(), OpenError> {
        if self.conn.is_some() {
            return Ok(());
        }
        let target = self.target.clone();
        let heartbeat = self.heartbeat.take().filter(Heartbeat::is_alive);
        let task = self.rt.spawn(async move {
            tokio::time::timeout(OPEN_TIMEOUT, Box::pin(target.connect(heartbeat)))
                .await
                .map_err(|_| format!("connect: timed out after {}s", OPEN_TIMEOUT.as_secs()))?
        });
        let (conn, heartbeat) = self
            .rt
            .block_on(task)
            .map_err(|e| friendly("connect task", e))??;
        self.conn = Some(conn);
        self.heartbeat = heartbeat;
        Ok(())
    }

    fn drop_conn(&mut self) {
        if let Some(c) = self.conn.take() {
            // Dropping inside the runtime lets the stream handles send their FINs.
            let task = self.rt.spawn(async move {
                drop(c.diag);
                if let Some(mut tunnel) = c.tunnel {
                    let _ = tunnel.adapter.close().await;
                }
            });
            let _ = self.rt.block_on(task);
        }
    }

    /// Reads, and over Lockdown reads again when what failed was left from earlier: first the
    /// service connection, which iOS closes when any heartbeat of this record does, then the
    /// heartbeat, which a suspended app cannot answer. Only a failure with both of them new
    /// is reported. Remote Pairing leaves that to the app, which picks a loopback again.
    fn read(&mut self) -> Res<Vec<u8>> {
        let registry = loop {
            let kept_conn = self.conn.is_some();
            let kept_heartbeat = self.heartbeat.as_ref().is_some_and(Heartbeat::is_alive);
            match self.read_once() {
                Ok(registry) => break registry,
                Err(e) if matches!(*self.target, Target::Remote(..)) => return Err(e),
                Err(_) if kept_conn => {}
                Err(_) if kept_heartbeat => self.heartbeat = None,
                Err(e) => return Err(e),
            }
        };
        let mut out = Vec::new();
        plist::Value::Dictionary(registry)
            .to_writer_xml(&mut out)
            .map_err(|e| friendly("plist encode", e))?;
        Ok(out)
    }

    /// One attempt. The connection is dropped when it fails.
    fn read_once(&mut self) -> Res<plist::Dictionary> {
        self.ensure_connected().map_err(|e| e.message)?;
        let mut conn = self.conn.take().expect("connected");
        let task = self.rt.spawn(async move {
            let r = tokio::time::timeout(READ_TIMEOUT, Box::pin(read_registry(&mut conn)))
                .await
                .map_err(|_| format!("IORegistry request: timed out after {}s", READ_TIMEOUT.as_secs()))
                .and_then(|r| r);
            (conn, r)
        });
        let r = match self.rt.block_on(task) {
            Ok((conn, r)) => {
                self.conn = Some(conn);
                r
            }
            Err(e) => return Err(friendly("read task", e)),
        };
        if r.is_err() {
            self.drop_conn();
        }
        r
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.drop_conn();
    }
}

// ---------------------------------------------------------------------------------------
// C API

fn set_err(err: *mut *mut c_char, msg: &str) {
    if err.is_null() {
        return;
    }
    let c = CString::new(msg.replace('\0', " ")).unwrap_or_default();
    unsafe { *err = c.into_raw() };
}

fn guarded<T>(err: *mut *mut c_char, fallback: T, f: impl FnOnce() -> Res<T>) -> T {
    if !err.is_null() {
        unsafe { *err = std::ptr::null_mut() };
    }
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(v)) => v,
        Ok(Err(e)) => {
            set_err(err, &e);
            fallback
        }
        Err(p) => {
            let m = p
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| p.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "unknown panic".into());
            set_err(err, &format!("internal error: {m}"));
            fallback
        }
    }
}

/// Validates the file offline before replacing a saved record. See miniwatts_rp.h.
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_pairing_kind(pairing: *const u8, len: usize) -> c_int {
    if pairing.is_null() || len == 0 {
        return 0;
    }
    catch_unwind(|| {
        let bytes = unsafe { std::slice::from_raw_parts(pairing, len) };
        match Pairing::parse(bytes) {
            Ok(Pairing::Remote(_)) => 1,
            Ok(Pairing::Lockdown(_)) => 2,
            Err(_) => 0,
        }
    })
    .unwrap_or(0)
}

/// Opens a session and connects immediately. Returns NULL and sets `*err` on failure.
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_session_open(
    endpoint: *const c_char,
    pairing: *const u8,
    pairing_len: usize,
    err: *mut *mut c_char,
) -> *mut Session {
    mwrp_session_open_with_status(endpoint, pairing, pairing_len, std::ptr::null_mut(), err)
}

/// Like mwrp_session_open, with a separate permission flag for retry policy.
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_session_open_with_status(
    endpoint: *const c_char,
    pairing: *const u8,
    pairing_len: usize,
    permission_denied: *mut c_int,
    err: *mut *mut c_char,
) -> *mut Session {
    if !permission_denied.is_null() {
        unsafe { *permission_denied = 0 };
    }
    guarded(err, std::ptr::null_mut(), || {
        if endpoint.is_null() || pairing.is_null() || pairing_len == 0 {
            return Err("invalid arguments: endpoint and pairing data are required".into());
        }
        let ep = unsafe { CStr::from_ptr(endpoint) }
            .to_str()
            .map_err(|_| "endpoint is not UTF-8".to_string())?
            .trim()
            .to_string();
        let bytes = unsafe { std::slice::from_raw_parts(pairing, pairing_len) };
        let target = Target::new(ep, Pairing::parse(bytes)?)?;
        let mut s = Session::new(target)?;
        s.ensure_connected().map_err(|e| {
            if e.denied && !permission_denied.is_null() {
                unsafe { *permission_denied = 1 };
            }
            e.message
        })?;
        Ok(Box::into_raw(Box::new(s)))
    })
}

/// Reads `IOPMPowerSource` as an XML plist. Returns 0 on success (`*out`/`*out_len` set,
/// free with `mwrp_free_bytes`), -1 on failure (`*err` set). Reconnects if the previous
/// read failed.
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_session_read(
    session: *mut Session,
    out: *mut *mut u8,
    out_len: *mut usize,
    err: *mut *mut c_char,
) -> c_int {
    guarded(err, -1, || {
        if session.is_null() || out.is_null() || out_len.is_null() {
            return Err("invalid arguments".into());
        }
        let s = unsafe { &mut *session };
        let bytes = s.read()?.into_boxed_slice();
        let len = bytes.len();
        unsafe {
            *out_len = len;
            *out = Box::into_raw(bytes) as *mut u8;
        }
        Ok(0)
    })
}

/// 1 when the session currently holds a live connection (the next read reuses it).
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_session_is_connected(session: *const Session) -> c_int {
    if session.is_null() {
        return 0;
    }
    unsafe { (*session).conn.is_some() as c_int }
}

#[unsafe(no_mangle)]
pub extern "C" fn mwrp_session_close(session: *mut Session) {
    if session.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| drop(unsafe { Box::from_raw(session) })));
}

#[unsafe(no_mangle)]
pub extern "C" fn mwrp_free_bytes(ptr: *mut u8, len: usize) {
    if ptr.is_null() {
        return;
    }
    unsafe {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)));
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn mwrp_free_string(s: *mut c_char) {
    if s.is_null() {
        return;
    }
    unsafe { drop(CString::from_raw(s)) };
}

// ---------------------------------------------------------------------------------------
// Port discovery
//
// The Remote Pairing listener's port is assigned by the system. It was 49152 for a long
// time and moved to 56687 with iOS 27.3 (24C69); an update or a restart can move it again.
// So the port is found rather than assumed:
//   1. the preferred port (the last one that worked), through each loopback host;
//   2. otherwise every port from 49152 up that is listening on this device's 127.0.0.1,
//      each checked through the loopback hosts in turn.
// Ports are listed on 127.0.0.1 because a proxy's TUN accepts every TCP connect to the
// loopback address, so probing there would show every port as open. A port counts only
// when an RPPairing hello sent through the loopback gets a reply that starts with the
// RPPairing magic. The hello is the first, unauthenticated step of pair-verify; it changes
// nothing on the device.

/// Bottom of the dynamic port range the listener is assigned from.
const DYNAMIC_PORT_START: u16 = 49152;
const RP_MAGIC: &[u8] = b"RPPairing";
/// Bounds the hello round trip on one candidate.
const PROBE_TIMEOUT: Duration = Duration::from_secs(2);
/// A localhost connect to a closed port is refused at once; this only bounds a stuck one.
const SCAN_CONNECT_TIMEOUT: Duration = Duration::from_millis(300);
/// Concurrent connects while listing local listeners. An iOS app starts with a soft limit
/// of 256 descriptors, so this stays well under it.
const SCAN_CONCURRENCY: usize = 48;

fn rp_hello() -> Vec<u8> {
    let body = br#"{"message":{"plain":{"_0":{"request":{"_0":{"handshake":{"_0":{"hostOptions":{"attemptPairVerify":true},"wireProtocolVersion":19}}}}}}},"originatedBy":"host","sequenceNumber":0}"#;
    let mut v = Vec::with_capacity(RP_MAGIC.len() + 2 + body.len());
    v.extend_from_slice(RP_MAGIC);
    v.extend_from_slice(&(body.len() as u16).to_be_bytes());
    v.extend_from_slice(body);
    v
}

/// Whether `host:port` answers an RPPairing hello like the Remote Pairing listener does.
async fn is_rp(host: &str, port: u16) -> bool {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let attempt = async {
        let mut s = tokio::net::TcpStream::connect((host, port)).await.ok()?;
        s.write_all(&rp_hello()).await.ok()?;
        let mut got = [0u8; 9];
        s.read_exact(&mut got).await.ok()?;
        Some(got == *RP_MAGIC)
    };
    matches!(tokio::time::timeout(PROBE_TIMEOUT, attempt).await, Ok(Some(true)))
}

/// Every port from 49152 up that accepts a connect on 127.0.0.1, ascending.
async fn local_listeners() -> Vec<u16> {
    let gate = std::sync::Arc::new(tokio::sync::Semaphore::new(SCAN_CONCURRENCY));
    let mut set = tokio::task::JoinSet::new();
    for port in DYNAMIC_PORT_START..=u16::MAX {
        let permit = gate.clone().acquire_owned().await.expect("semaphore open");
        set.spawn(async move {
            let _permit = permit;
            let open = tokio::time::timeout(
                SCAN_CONNECT_TIMEOUT,
                tokio::net::TcpStream::connect(("127.0.0.1", port)),
            )
            .await
            .map(|r| r.is_ok())
            .unwrap_or(false);
            open.then_some(port)
        });
    }
    let mut found = Vec::new();
    while let Some(r) = set.join_next().await {
        if let Ok(Some(p)) = r {
            found.push(p);
        }
    }
    found.sort_unstable();
    found
}

/// `host:port` of the Remote Pairing listener through the first loopback host that reaches
/// it, or an explanation. `scan` false stops after the preferred port.
async fn discover(hosts: &[String], preferred: Option<u16>, scan: bool) -> Res<String> {
    let quick: Vec<u16> = preferred.filter(|&p| p != 0).into_iter().collect();
    for host in hosts {
        for &p in &quick {
            if is_rp(host, p).await {
                return Ok(format!("{host}:{p}"));
            }
        }
    }
    let tried = match quick.first() {
        Some(p) => format!("the remembered port {p}"),
        None => "no remembered port".to_string(),
    };
    if !scan {
        return Err(format!(
            "Remote Pairing did not answer on {tried} through {}; not scanning for it now",
            hosts.join(", ")
        ));
    }
    let listeners: Vec<u16> = local_listeners().await.into_iter().filter(|p| !quick.contains(p)).collect();
    for host in hosts {
        for &p in &listeners {
            if is_rp(host, p).await {
                return Ok(format!("{host}:{p}"));
            }
        }
    }
    Err(format!(
        "Remote Pairing port not found: {tried} did not answer, and none of the {} local listener(s) from 49152 up \
         ({}) answered as Remote Pairing through {}{}",
        listeners.len(),
        if listeners.is_empty() { "none".to_string() } else {
            listeners.iter().map(|p| p.to_string()).collect::<Vec<_>>().join(", ")
        },
        hosts.join(", "),
        " (the port is assigned by the system; this needs a loopback that brings the connection back \
         from another address, such as Surge iOS's WireGuard loopback module or a Surge Mac gateway)"
    ))
}

/// Finds the Remote Pairing endpoint. `hosts` is a comma-separated list of loopback hosts
/// tried in order; `preferred_port` (0 for none) is tried first; with `allow_scan`
/// 0 the local port scan is skipped. Returns "host:port" (free with `mwrp_free_string`),
/// or NULL with `*err` set. Blocking: a scan takes about two seconds.
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_discover(
    hosts: *const c_char,
    preferred_port: u16,
    allow_scan: c_int,
    err: *mut *mut c_char,
) -> *mut c_char {
    guarded(err, std::ptr::null_mut(), || {
        if hosts.is_null() {
            return Err("invalid arguments: hosts is required".into());
        }
        let list: Vec<String> = unsafe { CStr::from_ptr(hosts) }
            .to_str()
            .map_err(|_| "hosts is not UTF-8".to_string())?
            .split(',')
            .map(|h| h.trim().to_string())
            .filter(|h| !h.is_empty())
            .collect();
        if list.is_empty() {
            return Err("invalid arguments: no hosts".into());
        }
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|e| friendly("tokio runtime", e))?;
        let preferred = (preferred_port != 0).then_some(preferred_port);
        let ep = rt.block_on(discover(&list, preferred, allow_scan != 0))?;
        CString::new(ep)
            .map(CString::into_raw)
            .map_err(|_| "endpoint contained a NUL".to_string())
    })
}
