//! The lo0 route to this device's own lockdownd.

use std::io;
use std::net::Ipv4Addr;
use tokio::net::TcpStream;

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
/// `dial` is used for the lockdown port and for every service port lockdown allocates, so
/// the whole session — StartService, the diagnostics_relay TLS socket, the reads — rides the
/// same loopback path.
pub(crate) struct LoopbackTcpProvider {
    pub(crate) device_ip: Ipv4Addr,
}

impl LoopbackTcpProvider {
    #[cfg(target_vendor = "apple")]
    pub(crate) async fn dial(&self, port: u16) -> io::Result<TcpStream> {
        // The connect is started non-blocking; wait for it to finish, then surface any error.
        let stream = TcpStream::from_std(loopback_connect(self.device_ip, port)?)?;
        stream.writable().await?;
        match stream.take_error()? {
            Some(error) => Err(error),
            None => Ok(stream),
        }
    }

    /// The Linux test binary has no sandbox, so a plain connection stands in.
    #[cfg(not(target_vendor = "apple"))]
    pub(crate) async fn dial(&self, port: u16) -> io::Result<TcpStream> {
        TcpStream::connect((self.device_ip, port)).await
    }
}

/// A failure to prepare the socket, before anything was dialled. Never of kind
/// `PermissionDenied`, whatever the errno: on this route that kind means iOS refused the
/// connection (`Kind::Denied`), and the app then stops retrying.
#[cfg(target_vendor = "apple")]
fn setup_error(what: &str, error: io::Error) -> io::Error {
    io::Error::other(format!("loopback socket setup ({what}): {error}"))
}

#[cfg(target_vendor = "apple")]
fn set_int_option(
    fd: libc::c_int,
    level: libc::c_int,
    name: libc::c_int,
    value: libc::c_int,
    what: &str,
) -> io::Result<()> {
    let rc = unsafe {
        libc::setsockopt(
            fd,
            level,
            name,
            &value as *const libc::c_int as *const libc::c_void,
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        )
    };
    if rc == 0 { Ok(()) } else { Err(setup_error(what, io::Error::last_os_error())) }
}

/// Opens a non-blocking socket connecting to `device_ip:port` over the loopback interface,
/// with the IPv4-mapped-IPv6 + `IPV6_BOUND_IF=lo0` technique above. An option that cannot be
/// set is an error: without the lo0 binding this would be the plain connect the sandbox
/// refuses. `EINPROGRESS` is tolerated (the caller awaits completion); every other connect
/// error — the sandbox's `EPERM` included — surfaces at once.
#[cfg(target_vendor = "apple")]
fn loopback_connect(device_ip: Ipv4Addr, port: u16) -> io::Result<std::net::TcpStream> {
    use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};

    unsafe {
        let fd = libc::socket(libc::AF_INET6, libc::SOCK_STREAM, 0);
        if fd < 0 {
            return Err(setup_error("socket", io::Error::last_os_error()));
        }
        // Closes the descriptor on every way out but the last.
        let socket = OwnedFd::from_raw_fd(fd);
        let raw = socket.as_raw_fd();

        set_int_option(raw, libc::SOL_SOCKET, libc::SO_NOSIGPIPE, 1, "SO_NOSIGPIPE")?;
        // Dual-stack, so the IPv4-mapped destination is carried as IPv4.
        set_int_option(raw, libc::IPPROTO_IPV6, libc::IPV6_V6ONLY, 0, "IPV6_V6ONLY")?;
        // Force the socket onto lo0: this is what sidesteps the sandbox deny.
        let lo = libc::if_nametoindex(c"lo0".as_ptr());
        if lo == 0 {
            return Err(setup_error("lo0", io::Error::last_os_error()));
        }
        set_int_option(raw, libc::IPPROTO_IPV6, libc::IPV6_BOUND_IF, lo as libc::c_int, "bind to lo0")?;

        // tokio needs a non-blocking socket, and a blocking connect would hold its worker.
        let flags = libc::fcntl(raw, libc::F_GETFL, 0);
        if flags < 0 || libc::fcntl(raw, libc::F_SETFL, flags | libc::O_NONBLOCK) < 0 {
            return Err(setup_error("O_NONBLOCK", io::Error::last_os_error()));
        }

        let mut addr: libc::sockaddr_in6 = std::mem::zeroed();
        addr.sin6_family = libc::AF_INET6 as libc::sa_family_t;
        addr.sin6_len = std::mem::size_of::<libc::sockaddr_in6>() as u8;
        addr.sin6_port = port.to_be();
        addr.sin6_addr.s6_addr = device_ip.to_ipv6_mapped().octets();

        let rc = libc::connect(
            raw,
            &addr as *const libc::sockaddr_in6 as *const libc::sockaddr,
            std::mem::size_of::<libc::sockaddr_in6>() as libc::socklen_t,
        );
        if rc != 0 {
            let error = io::Error::last_os_error();
            if error.raw_os_error() != Some(libc::EINPROGRESS) {
                return Err(error);
            }
        }
        Ok(socket.into())
    }
}

#[cfg(all(test, target_vendor = "apple"))]
mod tests {
    use super::*;
    use crate::error::{Error, Kind, Route};
    use crate::testing::listener;

    #[test]
    fn socket_setup_failures_are_not_permission_denials() {
        let failed = setup_error("bind to lo0", io::Error::from_raw_os_error(libc::EPERM));
        let error = Error::at("Lockdown TCP", Route::Direct, &failed.into());
        assert_eq!(error.kind, Kind::Other);
        let message = error.to_string();
        assert!(message.contains("bind to lo0") && message.contains("os error 1"), "{message}");
        assert!(set_int_option(-1, libc::IPPROTO_IPV6, libc::IPV6_BOUND_IF, 1, "bind to lo0").is_err());
    }

    /// The route itself, against a listener of our own.
    #[tokio::test]
    async fn the_loopback_route_reaches_an_ipv4_listener() {
        let listener = listener();
        let provider = LoopbackTcpProvider { device_ip: Ipv4Addr::LOCALHOST };
        let stream = provider.dial(listener.local_addr().unwrap().port()).await.unwrap();
        let (accepted, _) = listener.accept().unwrap();
        assert_eq!(accepted.peer_addr().unwrap().port(), stream.local_addr().unwrap().port());
    }

    #[tokio::test]
    async fn a_port_nobody_listens_on_is_refused_and_not_a_denial() {
        let provider = LoopbackTcpProvider { device_ip: Ipv4Addr::LOCALHOST };
        let error = provider.dial(1).await.unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::ConnectionRefused);
    }
}
