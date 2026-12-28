//! MiniWatts Remote Pairing battery reader.
//!
//! Connects back to the very device it runs on through Remote Pairing, opens the
//! lockdown `com.apple.mobile.diagnostics_relay` service over the RSD tunnel and asks it
//! for the `IOPMPowerSource` registry entry. Inside the app sandbox that entry carries two
//! keys; through diagnostics_relay it carries the full set (raw mAh, voltage, current…).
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
//! reads; when a read fails the connection is dropped and the next read reconnects.
//!
//! Only pair-verify is ever attempted. There is no code path to pair-setup: a pairing file
//! that the device rejects is an error, never a prompt on the device.

use idevice::diagnostics_relay::DiagnosticsRelayClient;
use idevice::remote_pairing::{
    RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
};
use idevice::RsdService;
use std::ffi::{CStr, CString, c_char, c_int};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::time::Duration;

const HOST_NAME: &str = "miniwatts-rp";
const OPEN_TIMEOUT: Duration = Duration::from_secs(20);
const READ_TIMEOUT: Duration = Duration::from_secs(10);
/// The first TCP connect alone. A loopback that is down usually fails at once (DNS without
/// a record, a RST); this only bounds one that swallows the SYN, so the next candidate is
/// tried without waiting for the whole `OPEN_TIMEOUT`.
const TCP_CONNECT_TIMEOUT: Duration = Duration::from_secs(4);

type Res<T> = Result<T, String>;

/// Everything that has to stay alive for the diagnostics_relay connection to keep working.
/// Field order is drop order: the service socket goes first, the RP control channel last.
struct Conn {
    diag: DiagnosticsRelayClient,
    adapter: idevice::tcp::handle::AdapterHandle,
    _rpc: RemotePairingClient<RpPairingSocket<tokio::net::TcpStream>>,
}

pub struct Session {
    rt: tokio::runtime::Runtime,
    endpoint: String,
    pairing: RpPairingFile,
    conn: Option<Conn>,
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

async fn connect(endpoint: &str, pairing: &RpPairingFile) -> Res<Conn> {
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
    Ok(Conn { diag, adapter, _rpc: rpc })
}

async fn read_registry(conn: &mut Conn) -> Res<plist::Dictionary> {
    let d = conn
        .diag
        .ioregistry(None, None, Some("IOPMPowerSource"))
        .await
        .map_err(|e| friendly("IORegistry request", e))?;
    match d {
        Some(d) if !d.is_empty() => Ok(d),
        _ => Err("IORegistry request: IOPMPowerSource came back empty".into()),
    }
}

impl Session {
    fn new(endpoint: String, pairing: RpPairingFile) -> Res<Self> {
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
        Ok(Self { rt, endpoint, pairing, conn: None })
    }

    fn ensure_connected(&mut self) -> Res<()> {
        if self.conn.is_some() {
            return Ok(());
        }
        let (ep, pf) = (self.endpoint.clone(), self.pairing.clone());
        let task = self.rt.spawn(async move {
            tokio::time::timeout(OPEN_TIMEOUT, Box::pin(connect(&ep, &pf)))
                .await
                .map_err(|_| format!("connect: timed out after {}s", OPEN_TIMEOUT.as_secs()))?
        });
        let c = self
            .rt
            .block_on(task)
            .map_err(|e| friendly("connect task", e))??;
        self.conn = Some(c);
        Ok(())
    }

    fn drop_conn(&mut self) {
        if let Some(mut c) = self.conn.take() {
            // Dropping inside the runtime lets the stream handles send their FINs.
            let task = self.rt.spawn(async move {
                drop(c.diag);
                let _ = c.adapter.close().await;
            });
            let _ = self.rt.block_on(task);
        }
    }

    fn read(&mut self) -> Res<Vec<u8>> {
        self.ensure_connected()?;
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
        match r {
            Ok(d) => {
                let mut out = Vec::new();
                plist::Value::Dictionary(d)
                    .to_writer_xml(&mut out)
                    .map_err(|e| friendly("plist encode", e))?;
                Ok(out)
            }
            Err(e) => {
                self.drop_conn();
                Err(e)
            }
        }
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

/// Opens a session and connects immediately. `endpoint` is `host:port`; `pairing` is the
/// RP pairing plist (XML or binary). Returns NULL and sets `*err` on failure.
#[unsafe(no_mangle)]
pub extern "C" fn mwrp_session_open(
    endpoint: *const c_char,
    pairing: *const u8,
    pairing_len: usize,
    err: *mut *mut c_char,
) -> *mut Session {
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
        let pf = RpPairingFile::from_bytes(bytes)
            .map_err(|e| friendly("pairing file is not a Remote Pairing plist", e))?;
        let mut s = Session::new(ep, pf)?;
        s.ensure_connected()?;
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
