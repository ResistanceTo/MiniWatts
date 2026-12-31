//! Finding the Remote Pairing listener's port.
//!
//! The port is assigned by the system. It was 49152 for a long time and moved to 56687 with
//! iOS 27.3 (24C69); an update or a restart can move it again. So it is found rather than
//! assumed:
//!   1. the preferred port (the last one that worked), through each loopback host;
//!   2. otherwise every port from 49152 up that is listening on this device's 127.0.0.1,
//!      each checked through the loopback hosts.
//!
//! Ports are listed on 127.0.0.1 because a proxy's TUN accepts every TCP connect to the
//! loopback address, so probing there would show every port as open. A port counts only
//! when an RPPairing hello sent through the loopback gets a reply that starts with the
//! RPPairing magic. The hello is the first, unauthenticated step of pair-verify; it changes
//! nothing on the device.

use crate::error::{Error, Result};
use crate::remote::resolve;
use std::net::{Ipv4Addr, SocketAddr};
use std::ops::RangeInclusive;
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::{OnceCell, Semaphore};
use tokio::task::JoinSet;
use tokio::time::timeout;

/// The dynamic port range the listener is assigned from.
pub(crate) const DYNAMIC_PORTS: RangeInclusive<u16> = 49152..=u16::MAX;
const RP_MAGIC: &[u8; 9] = b"RPPairing";
/// Bounds the lookup of one host's name.
const LOOKUP_TIMEOUT: Duration = Duration::from_secs(2);
/// Bounds the hello round trip on one candidate.
const PROBE_TIMEOUT: Duration = Duration::from_secs(2);
/// A localhost connect to a closed port is refused at once; this only bounds a stuck one.
const SCAN_CONNECT_TIMEOUT: Duration = Duration::from_millis(300);
/// Concurrent connects, while listing local listeners and while probing them. An iOS app
/// starts with a soft limit of 256 descriptors, so this stays well under it.
const CONCURRENCY: usize = 48;

/// `host:port` of the Remote Pairing listener through the first loopback host that reaches
/// it, or an explanation. `listeners` lists the ports to try when the preferred one does not
/// answer; it is not started before that, and None stops after the preferred port.
pub(crate) async fn discover(
    hosts: &[&str],
    preferred: Option<u16>,
    listeners: Option<impl Future<Output = Vec<u16>>>,
) -> Result<String> {
    let candidates: Vec<_> = hosts.iter().map(|name| Arc::new(Host::new(name))).collect();
    if let Some(found) = first_answer(&candidates, preferred.as_slice()).await {
        return Ok(found);
    }
    let Some(listeners) = listeners else {
        return Err(not_found(hosts, preferred, None));
    };
    let mut ports = listeners.await;
    ports.retain(|&port| Some(port) != preferred);
    first_answer(&candidates, &ports).await.ok_or_else(|| not_found(hosts, preferred, Some(&ports)))
}

/// What was tried, for someone who may never have heard of a port. `scanned` is None when
/// only the remembered port was.
fn not_found(hosts: &[&str], remembered: Option<u16>, scanned: Option<&[u16]>) -> Error {
    let hosts = hosts.join(", ");
    Error::no_loopback(match (remembered, scanned) {
        (Some(port), None) => format!(
            "Remote Pairing did not answer on the remembered port {port} through {hosts}; \
             not scanning for another now"
        ),
        (None, None) => "The Remote Pairing port is not known yet; not scanning for it now".into(),
        (_, Some(ports)) => {
            let remembered = match remembered {
                Some(port) => format!("the remembered port {port} did not answer, and "),
                None => String::new(),
            };
            let scanned = if ports.is_empty() {
                format!("nothing{} is listening from 49152 up", if remembered.is_empty() { "" } else { " else" })
            } else {
                let ports: Vec<_> = ports.iter().map(u16::to_string).collect();
                format!("no local listener from 49152 up ({}) answered as Remote Pairing", ports.join(", "))
            };
            format!("Remote Pairing port not found through {hosts}: {remembered}{scanned}")
        }
    })
}

/// A loopback host. Its name is looked up when it is first needed and once only.
struct Host {
    name: String,
    addresses: OnceCell<Vec<SocketAddr>>,
}

impl Host {
    fn new(name: &str) -> Self {
        Self { name: name.into(), addresses: OnceCell::new() }
    }

    /// Whether the port answers as Remote Pairing. A name that does not resolve in time has no
    /// addresses, and nothing answers there.
    async fn answers(&self, port: u16) -> bool {
        let lookup = || async {
            match timeout(LOOKUP_TIMEOUT, resolve((self.name.clone(), 0))).await {
                Ok(Ok(addresses)) => addresses,
                _ => Vec::new(),
            }
        };
        let mut addresses = self.addresses.get_or_init(lookup).await.clone();
        for address in &mut addresses {
            address.set_port(port);
        }
        is_rp(&addresses).await
    }

    /// An IPv6 address takes brackets, or its last group and the port could not be told apart.
    fn endpoint(&self, port: u16) -> String {
        if self.name.contains(':') { format!("[{}]:{port}", self.name) } else { format!("{}:{port}", self.name) }
    }
}

/// The first endpoint that answers, in the order of the hosts and then of the ports. All are
/// asked at once, so a host that swallows the connect costs its two seconds once rather than
/// once a port; but an earlier one is always heard out before a later one is taken. Whatever
/// is still being asked when it returns ends with the runtime.
async fn first_answer(hosts: &[Arc<Host>], ports: &[u16]) -> Option<String> {
    let gate = Arc::new(Semaphore::new(CONCURRENCY));
    let mut probes = Vec::new();
    for host in hosts {
        for &port in ports {
            let (host, gate) = (host.clone(), gate.clone());
            probes.push(tokio::spawn(async move {
                let _permit = gate.acquire().await;
                host.answers(port).await.then(|| host.endpoint(port))
            }));
        }
    }
    for probe in probes {
        if let Ok(Some(endpoint)) = probe.await {
            return Some(endpoint);
        }
    }
    None
}

fn rp_hello() -> Vec<u8> {
    let body = br#"{"message":{"plain":{"_0":{"request":{"_0":{"handshake":{"_0":{"hostOptions":{"attemptPairVerify":true},"wireProtocolVersion":19}}}}}}},"originatedBy":"host","sequenceNumber":0}"#;
    let mut hello = Vec::with_capacity(RP_MAGIC.len() + 2 + body.len());
    hello.extend_from_slice(RP_MAGIC);
    hello.extend_from_slice(&(body.len() as u16).to_be_bytes());
    hello.extend_from_slice(body);
    hello
}

/// Whether the address answers an RPPairing hello like the Remote Pairing listener does.
async fn is_rp(addresses: &[SocketAddr]) -> bool {
    let attempt = async {
        let mut stream = TcpStream::connect(addresses).await?;
        stream.write_all(&rp_hello()).await?;
        let mut got = [0; RP_MAGIC.len()];
        stream.read_exact(&mut got).await?;
        Ok::<_, std::io::Error>(got == *RP_MAGIC)
    };
    matches!(timeout(PROBE_TIMEOUT, attempt).await, Ok(Ok(true)))
}

/// Every port of the range that accepts a connect on 127.0.0.1, ascending.
pub(crate) async fn local_listeners(range: RangeInclusive<u16>) -> Vec<u16> {
    let mut scans = JoinSet::new();
    for first in 0..CONCURRENCY {
        let ports = range.clone().skip(first).step_by(CONCURRENCY);
        scans.spawn(async move {
            let mut open = Vec::new();
            for port in ports {
                let connect = TcpStream::connect((Ipv4Addr::LOCALHOST, port));
                if matches!(timeout(SCAN_CONNECT_TIMEOUT, connect).await, Ok(Ok(_))) {
                    open.push(port);
                }
            }
            open
        });
    }
    let mut found = scans.join_all().await.concat();
    found.sort_unstable();
    found
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::Kind;
    use crate::testing::{listener, listeners};
    use idevice::remote_pairing::{RemotePairingClient, RpPairingSocket};
    use std::future::{Ready, ready};
    use std::io::{Read, Write};
    use std::net::{IpAddr, Ipv6Addr, TcpListener};

    /// What a listener does with a connection.
    #[derive(Clone, Copy)]
    enum Acts {
        AnswersAfter(Duration),
        AnswersWith(&'static [u8]),
        Closes,
        StaysSilent,
    }
    const AT_ONCE: Duration = Duration::ZERO;
    /// Long enough for whoever is asked at the same moment to be first.
    const LATER: Duration = Duration::from_millis(300);

    /// Serves every connection until the test process ends, and returns the port.
    fn serve(listener: TcpListener, acts: Acts) -> u16 {
        let port = listener.local_addr().unwrap().port();
        std::thread::spawn(move || {
            let mut silent = Vec::new();
            for stream in listener.incoming() {
                let mut stream = stream.unwrap();
                let mut hello = vec![0; rp_hello().len()];
                if stream.read_exact(&mut hello).is_err() {
                    continue;
                }
                assert_eq!(hello, rp_hello());
                match acts {
                    Acts::AnswersAfter(delay) => {
                        std::thread::sleep(delay);
                        let _ = stream.write_all(b"RPPairing\0\x02{}");
                    }
                    Acts::AnswersWith(bytes) => drop(stream.write_all(bytes)),
                    Acts::Closes => {}
                    Acts::StaysSilent => silent.push(stream),
                }
            }
        });
        port
    }

    const NO_SCAN: Option<Ready<Vec<u16>>> = None;

    #[tokio::test]
    async fn only_the_magic_counts_as_an_answer() {
        for (acts, is_remote_pairing) in [
            (Acts::AnswersAfter(AT_ONCE), true),
            (Acts::AnswersWith(b"HTTP/1.1 400 Bad Request"), false),
            (Acts::AnswersWith(b"RPPair"), false),
            (Acts::Closes, false),
            (Acts::StaysSilent, false),
        ] {
            let port = serve(listener(), acts);
            assert_eq!(is_rp(&[(Ipv4Addr::LOCALHOST, port).into()]).await, is_remote_pairing);
        }
        assert!(!is_rp(&[(Ipv4Addr::LOCALHOST, 1).into()]).await, "nothing listens there");
        assert!(!is_rp(&[]).await, "a name that did not resolve");
    }

    /// The hello is written out here, so an update of idevice that changes its own shows up.
    #[tokio::test]
    async fn the_hello_is_what_idevice_sends() {
        let (ours, mut theirs) = tokio::io::duplex(4 << 10);
        tokio::spawn(async move {
            let _ = RemotePairingClient::new(RpPairingSocket::new(ours), "test").attempt_pair_verify().await;
        });
        let mut sent = vec![0; rp_hello().len()];
        theirs.read_exact(&mut sent).await.unwrap();
        assert_eq!(String::from_utf8_lossy(&sent), String::from_utf8_lossy(&rp_hello()));
        let more = timeout(Duration::from_millis(50), theirs.read_u8()).await;
        assert!(more.is_err(), "it sent more than the hello");
    }

    #[tokio::test]
    async fn the_preferred_port_saves_the_scan() {
        let port = serve(listener(), Acts::AnswersAfter(AT_ONCE));
        let scan = async { panic!("scanned with a port that answers") };
        let found = discover(&["127.0.0.1"], Some(port), Some(scan)).await.unwrap();
        assert_eq!(found, format!("127.0.0.1:{port}"));
    }

    #[tokio::test]
    async fn a_port_that_moved_is_found_among_the_listeners() {
        let old = serve(listener(), Acts::Closes);
        let other = serve(listener(), Acts::Closes);
        let new = serve(listener(), Acts::AnswersAfter(AT_ONCE));
        for preferred in [Some(old), None] {
            let found = discover(&["127.0.0.1"], preferred, Some(ready(vec![old, other, new]))).await.unwrap();
            assert_eq!(found, format!("127.0.0.1:{new}"));
        }
    }

    #[tokio::test]
    async fn an_earlier_port_wins_over_one_that_answers_sooner() {
        let slow = serve(listener(), Acts::AnswersAfter(LATER));
        let quick = serve(listener(), Acts::AnswersAfter(AT_ONCE));
        let found = discover(&["127.0.0.1"], None, Some(ready(vec![slow, quick]))).await.unwrap();
        assert_eq!(found, format!("127.0.0.1:{slow}"));
    }

    #[tokio::test]
    async fn an_earlier_host_wins_over_one_that_answers_sooner() {
        let hosts: [IpAddr; 2] = [Ipv6Addr::LOCALHOST.into(), Ipv4Addr::LOCALHOST.into()];
        let mut both = listeners(hosts);
        let port = serve(both.remove(0), Acts::AnswersAfter(LATER));
        serve(both.remove(0), Acts::AnswersAfter(AT_ONCE));
        assert_eq!(discover(&["::1", "127.0.0.1"], Some(port), NO_SCAN).await.unwrap(), format!("[::1]:{port}"));
        // Hosts come before ports: the first host's second port beats the second host's first.
        let second_only = serve(listener(), Acts::AnswersAfter(AT_ONCE));
        let found = discover(&["::1", "127.0.0.1"], None, Some(ready(vec![second_only, port]))).await.unwrap();
        assert_eq!(found, format!("[::1]:{port}"));
    }

    #[tokio::test]
    async fn a_host_that_does_not_answer_gives_way_to_the_next() {
        let port = serve(listener(), Acts::AnswersAfter(AT_ONCE));
        let found = discover(&["::1", "127.0.0.1"], Some(port), NO_SCAN).await.unwrap();
        assert_eq!(found, format!("127.0.0.1:{port}"));
    }

    #[test]
    fn what_was_not_found_is_said_in_a_sentence() {
        let hosts = ["10.7.0.1", "rp.loop"];
        for (remembered, scanned, expected) in [
            (Some(49152), None, "Remote Pairing did not answer on the remembered port 49152 through 10.7.0.1, rp.loop; not scanning for another now"),
            (None, None, "The Remote Pairing port is not known yet; not scanning for it now"),
            (Some(49152), Some(&[50000, 50001][..]), "Remote Pairing port not found through 10.7.0.1, rp.loop: the remembered port 49152 did not answer, and no local listener from 49152 up (50000, 50001) answered as Remote Pairing"),
            (None, Some(&[50000][..]), "Remote Pairing port not found through 10.7.0.1, rp.loop: no local listener from 49152 up (50000) answered as Remote Pairing"),
            (Some(49152), Some(&[][..]), "Remote Pairing port not found through 10.7.0.1, rp.loop: the remembered port 49152 did not answer, and nothing else is listening from 49152 up"),
            (None, Some(&[][..]), "Remote Pairing port not found through 10.7.0.1, rp.loop: nothing is listening from 49152 up"),
        ] {
            let error = not_found(&hosts, remembered, scanned);
            assert_eq!(error.kind, Kind::NoLoopback);
            let message = error.to_string();
            let hint = message.strip_prefix(expected).unwrap_or_else(|| panic!("{message}"));
            assert!(hint.starts_with(" (Remote Pairing needs a loopback "), "{hint}");
        }
    }

    #[tokio::test]
    async fn the_scan_lists_what_listens() {
        // Not the ports of `testing`: those tests wait for a connection of their own.
        let bind = |port| TcpListener::bind((Ipv4Addr::LOCALHOST, port)).ok();
        let open: Vec<_> = (18_100..18_200).filter_map(bind).take(3).collect();
        let open: Vec<_> = open.iter().map(|listener| listener.local_addr().unwrap().port()).collect();
        let found = local_listeners(18_100..=18_199).await;
        assert!(open.iter().all(|port| found.contains(port)) && found.is_sorted(), "{open:?} {found:?}");
    }
}
