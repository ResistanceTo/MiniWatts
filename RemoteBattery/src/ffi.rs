//! The C API, declared in include/miniwatts_rp.h.

use crate::discovery::{DYNAMIC_PORTS, discover, local_listeners};
use crate::error::{Error, Kind, Result};
use crate::pairing::Pairing;
use crate::session::Session;
use std::ffi::{CStr, CString, c_char, c_int};
use std::panic::{AssertUnwindSafe, catch_unwind};

const MWRP_PAIRING_INVALID: c_int = 0;
const MWRP_PAIRING_REMOTE: c_int = 1;
const MWRP_PAIRING_LOCKDOWN: c_int = 2;

/// Runs the body of a C function: an error or a panic comes back as `fallback`, with the
/// message in `*err`.
///
/// # Safety
/// `err` is null or valid for a write.
unsafe fn guarded<T>(err: *mut *mut c_char, fallback: T, body: impl FnOnce() -> Result<T>) -> T {
    let message = match catch_unwind(AssertUnwindSafe(body)) {
        Ok(Ok(value)) => {
            if !err.is_null() {
                unsafe { *err = std::ptr::null_mut() };
            }
            return value;
        }
        Ok(Err(error)) => error.to_string(),
        Err(panic) => {
            let text = panic.downcast_ref::<&str>().copied();
            let text = text.or_else(|| panic.downcast_ref::<String>().map(String::as_str));
            format!("internal error: {}", text.unwrap_or("unknown panic"))
        }
    };
    if !err.is_null() {
        unsafe { *err = string(message) };
    }
    fallback
}

/// A copy for the caller, to be freed with `mwrp_free_string`.
fn string(text: String) -> *mut c_char {
    CString::new(text.replace('\0', " ")).unwrap_or_default().into_raw()
}

/// # Safety
/// `text` is null or a NUL-terminated string that outlives `'a`.
unsafe fn str_arg<'a>(text: *const c_char, name: &str) -> Result<&'a str> {
    if text.is_null() {
        return Err(Error::new(format!("invalid arguments: {name} is required")));
    }
    unsafe { CStr::from_ptr(text) }.to_str().map_err(|_| Error::new(format!("{name} is not UTF-8")))
}

/// # Safety
/// `bytes` is null or points to `len` bytes that outlive `'a`.
unsafe fn bytes_arg<'a>(bytes: *const u8, len: usize) -> &'a [u8] {
    if bytes.is_null() { &[] } else { unsafe { std::slice::from_raw_parts(bytes, len) } }
}

/// Validates the file offline before replacing a saved record. See miniwatts_rp.h.
///
/// # Safety
/// `pairing` is null or points to `len` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_pairing_kind(pairing: *const u8, len: usize) -> c_int {
    let bytes = unsafe { bytes_arg(pairing, len) };
    match catch_unwind(|| Pairing::parse(bytes)) {
        Ok(Ok(Pairing::Remote(_))) => MWRP_PAIRING_REMOTE,
        Ok(Ok(Pairing::Lockdown(_))) => MWRP_PAIRING_LOCKDOWN,
        Ok(Err(_)) | Err(_) => MWRP_PAIRING_INVALID,
    }
}

/// Opens a session and connects immediately. Returns NULL and sets `*err` on failure, and
/// `*permission_denied` to 1 when that was iOS refusing the direct Lockdown connection.
///
/// # Safety
/// `endpoint` is null or a NUL-terminated string, `pairing` is null or points to
/// `pairing_len` bytes, and `permission_denied` and `err` are each null or valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_session_connect(
    endpoint: *const c_char,
    pairing: *const u8,
    pairing_len: usize,
    permission_denied: *mut c_int,
    err: *mut *mut c_char,
) -> *mut Session {
    let set_denied = |denied: bool| {
        if !permission_denied.is_null() {
            unsafe { *permission_denied = denied.into() };
        }
    };
    set_denied(false);
    let open = || {
        let endpoint = unsafe { str_arg(endpoint, "endpoint") }?.trim();
        let pairing = Pairing::parse(unsafe { bytes_arg(pairing, pairing_len) })?;
        let session = Session::open(endpoint, pairing).inspect_err(|e| set_denied(e.kind == Kind::Denied))?;
        Ok(Box::into_raw(Box::new(session)))
    };
    unsafe { guarded(err, std::ptr::null_mut(), open) }
}

/// Reads `IOPMPowerSource` as an XML plist. Returns 0 on success (`*out`/`*out_len` set,
/// free with `mwrp_free_bytes`), -1 on failure (`*err` set). Reconnects if the previous
/// read failed.
///
/// # Safety
/// `session` is null or came from `mwrp_session_connect`, has not been closed, and is not in use
/// on another thread. `out`, `out_len` and `err` are each null or valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_session_read(
    session: *mut Session,
    out: *mut *mut u8,
    out_len: *mut usize,
    err: *mut *mut c_char,
) -> c_int {
    let read = || {
        if session.is_null() || out.is_null() || out_len.is_null() {
            return Err(Error::new("invalid arguments: session, out and out_len are required"));
        }
        let bytes = unsafe { &*session }.read()?.into_boxed_slice();
        unsafe {
            *out_len = bytes.len();
            *out = Box::into_raw(bytes) as *mut u8;
        }
        Ok(0)
    };
    unsafe { guarded(err, -1, read) }
}

/// # Safety
/// `session` is null or came from `mwrp_session_connect`, has not been closed, and is not in use
/// on another thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_session_close(session: *mut Session) {
    if !session.is_null() {
        let session = unsafe { Box::from_raw(session) };
        let _ = catch_unwind(AssertUnwindSafe(|| drop(session)));
    }
}

/// Finds the Remote Pairing endpoint. `hosts` is a comma-separated list of loopback hosts,
/// the preferred one first; `preferred_port` (0 for none) is tried first; with `allow_scan`
/// 0 the local port scan is skipped. Returns "host:port" (free with `mwrp_free_string`),
/// or NULL with `*err` set. Blocking: a scan takes about two seconds, and a few more when a
/// host swallows the connect.
///
/// # Safety
/// `hosts` is null or a NUL-terminated string, and `err` is null or valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_discover(
    hosts: *const c_char,
    preferred_port: u16,
    allow_scan: c_int,
    err: *mut *mut c_char,
) -> *mut c_char {
    let find = || {
        let hosts = unsafe { str_arg(hosts, "hosts") }?;
        let hosts: Vec<&str> = hosts.split(',').map(str::trim).filter(|host| !host.is_empty()).collect();
        if hosts.is_empty() {
            return Err(Error::new("invalid arguments: no hosts"));
        }
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|e| Error::new(format!("tokio runtime: {e}")))?;
        let preferred = (preferred_port != 0).then_some(preferred_port);
        let scan = (allow_scan != 0).then(|| local_listeners(DYNAMIC_PORTS));
        rt.block_on(discover(&hosts, preferred, scan)).map(string)
    };
    unsafe { guarded(err, std::ptr::null_mut(), find) }
}

/// # Safety
/// `ptr` is null, or came from `mwrp_session_read` with this `len` and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_free_bytes(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
}

/// # Safety
/// `s` is null, or came from this library and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mwrp_free_string(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{encoded, listener, lockdown_record, remote_record};
    use std::io::{Read, Write};
    use std::ptr::{null, null_mut};

    /// Takes the message the way the app does, and frees it.
    fn take(err: *mut c_char) -> String {
        assert!(!err.is_null(), "a failure sets the message");
        let text = unsafe { CStr::from_ptr(err) }.to_str().unwrap().to_string();
        unsafe { mwrp_free_string(err) };
        text
    }

    fn open(endpoint: &CStr, record: &[u8]) -> (String, c_int) {
        let (mut denied, mut err) = (7, null_mut());
        let (bytes, len) = (record.as_ptr(), record.len());
        let session = unsafe { mwrp_session_connect(endpoint.as_ptr(), bytes, len, &mut denied, &mut err) };
        assert!(session.is_null());
        (take(err), denied)
    }

    #[test]
    fn null_arguments_are_errors_and_not_crashes() {
        let mut err = null_mut();
        let record = remote_record();
        unsafe {
            assert_eq!(mwrp_pairing_kind(null(), 0), MWRP_PAIRING_INVALID);
            assert_eq!(mwrp_pairing_kind(null(), 10), MWRP_PAIRING_INVALID);

            assert!(mwrp_session_connect(null(), record.as_ptr(), record.len(), null_mut(), &mut err).is_null());
            assert_eq!(take(err), "invalid arguments: endpoint is required");
            assert!(mwrp_session_connect(c"127.0.0.1:1".as_ptr(), null(), 10, null_mut(), &mut err).is_null());
            assert_eq!(take(err), "Invalid or incomplete pairing file");
            assert!(mwrp_session_connect(null(), null(), 0, null_mut(), null_mut()).is_null());

            assert_eq!(mwrp_session_read(null_mut(), null_mut(), null_mut(), &mut err), -1);
            assert!(take(err).starts_with("invalid arguments: "));
            assert_eq!(mwrp_session_read(null_mut(), null_mut(), null_mut(), null_mut()), -1);

            assert!(mwrp_discover(null(), 0, 0, &mut err).is_null());
            assert_eq!(take(err), "invalid arguments: hosts is required");
            assert!(mwrp_discover(c" , ".as_ptr(), 0, 0, &mut err).is_null());
            assert_eq!(take(err), "invalid arguments: no hosts");
            assert!(mwrp_discover(null(), 0, 0, null_mut()).is_null());

            mwrp_session_close(null_mut());
            mwrp_free_bytes(null_mut(), 10);
            mwrp_free_string(null_mut());
        }
    }

    #[test]
    fn a_failure_says_why_and_a_success_leaves_no_message() {
        let mut err = null_mut();
        let failed = unsafe { guarded(&mut err, -1, || Err(Error::new("a\0b — ü"))) };
        assert_eq!((failed, take(err).as_str()), (-1, "a b — ü"));
        let panicked = unsafe { guarded(&mut err, -1, || panic!("on purpose")) };
        assert_eq!((panicked, take(err).as_str()), (-1, "internal error: on purpose"));
        // Still holding the last message, already freed: a success has to clear it.
        assert_eq!(unsafe { guarded(&mut err, -1, || Ok(0)) }, 0);
        assert!(err.is_null());
    }

    #[test]
    fn the_kinds_are_the_ones_in_the_header() {
        let header = include_str!("../include/miniwatts_rp.h");
        for (name, value, record) in [
            ("MWRP_PAIRING_REMOTE", MWRP_PAIRING_REMOTE, remote_record()),
            ("MWRP_PAIRING_LOCKDOWN", MWRP_PAIRING_LOCKDOWN, encoded(&lockdown_record())),
        ] {
            assert!(header.contains(&format!("#define {name} {value}\n")));
            assert_eq!(unsafe { mwrp_pairing_kind(record.as_ptr(), record.len()) }, value);
        }
        assert_eq!(unsafe { mwrp_pairing_kind(b"x".as_ptr(), 1) }, MWRP_PAIRING_INVALID);
    }

    #[test]
    fn an_open_that_fails_is_not_a_denial_unless_ios_refused_it() {
        let (message, denied) = open(c"gateway.invalid", &encoded(&lockdown_record()));
        assert_eq!((message.as_str(), denied), ("Lockdown requires the device's IPv4 Wi-Fi address", 0));
        let (message, denied) = open(c" 127.0.0.1:1 ", &remote_record());
        assert!(message.starts_with("TCP connect: Connection refused"), "{message}");
        assert_eq!(denied, 0);
    }

    #[test]
    fn discovery_returns_an_endpoint_to_be_freed() {
        let listener = listener();
        let port = listener.local_addr().unwrap().port();
        std::thread::spawn(move || {
            let mut stream = listener.accept().unwrap().0;
            stream.read_exact(&mut [0; 11]).unwrap();
            stream.write_all(b"RPPairing").unwrap();
            let _ = stream.read_to_end(&mut Vec::new());
        });
        let mut err = null_mut();
        let found = unsafe { mwrp_discover(c"127.0.0.1".as_ptr(), port, 0, &mut err) };
        assert!(err.is_null());
        assert_eq!(take(found), format!("127.0.0.1:{port}"));

        let missing = unsafe { mwrp_discover(c"127.0.0.1".as_ptr(), 1, 0, &mut err) };
        assert!(missing.is_null());
        assert!(take(err).contains("the remembered port 1 through 127.0.0.1"));
    }
}
