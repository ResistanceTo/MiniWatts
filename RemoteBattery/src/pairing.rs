//! The two kinds of pairing record, and telling them apart.

use crate::error::{Error, Result};
use idevice::pairing_file::PairingFile;
use idevice::remote_pairing::RpPairingFile;

#[allow(clippy::large_enum_variant, reason = "there is one of these at a time")]
pub(crate) enum Pairing {
    Remote(RpPairingFile),
    Lockdown(PairingFile),
}

impl Pairing {
    // Use the same parsers at import and session open. Never surface parser output
    // (which may contain input data) or send one kind of record over the other route.
    pub(crate) fn parse(bytes: &[u8]) -> Result<Self> {
        let invalid = || Error::new("Invalid or incomplete pairing file");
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{encoded, lockdown_record, remote_record};

    #[test]
    fn each_kind_is_recognised() {
        assert!(matches!(Pairing::parse(&remote_record()), Ok(Pairing::Remote(_))));
        assert!(matches!(Pairing::parse(&encoded(&lockdown_record())), Ok(Pairing::Lockdown(_))));
    }

    #[test]
    fn anything_incomplete_is_refused_without_quoting_it() {
        let with = |key: &str, value: plist::Value| {
            let mut record = lockdown_record();
            record.insert(key.into(), value);
            encoded(&record)
        };
        let mut no_certificate = lockdown_record();
        no_certificate.remove("HostCertificate");
        for bytes in [
            vec![],
            b"secret".to_vec(),
            vec![b' '; 256 * 1024 + 1],
            with("HostID", " ".into()),
            with("HostPrivateKey", plist::Value::Data(vec![])),
            // Both kinds at once is neither.
            with("identifier", "secret".into()),
            encoded(&no_certificate),
        ] {
            let error = Pairing::parse(&bytes).err().expect("refused").to_string();
            assert_eq!(error, "Invalid or incomplete pairing file");
        }
    }
}
