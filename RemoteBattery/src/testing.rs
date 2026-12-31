//! What the tests of several modules share.

use idevice::remote_pairing::RpPairingFile;
use std::net::{IpAddr, Ipv4Addr, TcpListener};

/// A listener of our own on this machine. Below 49152: see CLAUDE.md on listening in macOS's
/// ephemeral range.
pub(crate) fn listener() -> TcpListener {
    listeners([Ipv4Addr::LOCALHOST.into()]).remove(0)
}

/// One listener on each address, all on the same port.
pub(crate) fn listeners<const N: usize>(addresses: [IpAddr; N]) -> Vec<TcpListener> {
    (18_000..18_100)
        .find_map(|port| addresses.iter().map(|&ip| TcpListener::bind((ip, port)).ok()).collect())
        .expect("a free port")
}

pub(crate) fn remote_record() -> Vec<u8> {
    RpPairingFile::generate("MiniWatts tests").to_bytes()
}

/// Synthetic parser input only: nothing in it can authenticate.
pub(crate) fn lockdown_record() -> plist::Dictionary {
    let mut record = plist::Dictionary::new();
    for key in ["DeviceCertificate", "HostCertificate", "RootCertificate", "HostPrivateKey", "RootPrivateKey"] {
        record.insert(key.into(), plist::Value::Data(vec![1, 2, 3]));
    }
    for key in ["HostID", "SystemBUID", "WiFiMACAddress"] {
        record.insert(key.into(), "test".into());
    }
    record
}

pub(crate) fn encoded(record: &plist::Dictionary) -> Vec<u8> {
    let mut bytes = Vec::new();
    plist::to_writer_binary(&mut bytes, record).unwrap();
    bytes
}
