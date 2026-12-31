//! Device test for the C API: open once, read N times, print a summary per read. See USAGE.
//! Prints no pairing material — only sizes, timings and battery values.
use miniwatts_rp::*;
use std::ffi::{CStr, CString, c_char};
use std::process::exit;
use std::ptr::null_mut;
use std::time::{Duration, Instant};

const USAGE: &str = "\
usage: mwrp-test ENDPOINT PAIRING_FILE [READS=3] [INTERVAL_S=5]
  ENDPOINT is one of
    IPV4         the device's own Wi-Fi address, for a Lockdown record
    HOST:PORT    a loopback and the listener's port, for a Remote Pairing record
    auto[:PORT]  look for the listener through 10.7.0.1 and rp.loop, on PORT first";

/// Takes over a string the library returned.
fn take(s: *mut c_char) -> String {
    if s.is_null() {
        return "(no message)".into();
    }
    let text = unsafe { CStr::from_ptr(s) }.to_string_lossy().into_owned();
    unsafe { mwrp_free_string(s) };
    text
}

fn int(d: &plist::Dictionary, k: &str) -> Option<i64> {
    d.get(k).and_then(|v| v.as_signed_integer().or(v.as_unsigned_integer().map(|u| u as i64)))
}

fn usage() -> ! {
    eprintln!("{USAGE}");
    exit(2)
}

/// The number at `index`, or `default` when there are not that many arguments.
fn number<T: std::str::FromStr>(args: &[String], index: usize, default: T) -> T {
    args.get(index).map_or(default, |text| text.parse().unwrap_or_else(|_| usage()))
}

fn find(preferred: u16) -> String {
    let mut err = null_mut();
    let t = Instant::now();
    let found = unsafe { mwrp_discover(c"10.7.0.1,rp.loop".as_ptr(), preferred, 1, &mut err) };
    let ms = t.elapsed().as_millis();
    if found.is_null() {
        eprintln!("discover FAILED after {ms} ms: {}", take(err));
        exit(1);
    }
    let endpoint = take(found);
    println!("discover (preferred={preferred}) -> {endpoint} in {ms} ms");
    endpoint
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if !(3..=5).contains(&args.len()) {
        usage();
    }
    let reads: usize = number(&args, 3, 3);
    let gap: u64 = number(&args, 4, 5);
    let pairing = std::fs::read(&args[2]).expect("read pairing file");
    let endpoint = match args[1].split_once(':') {
        None if args[1] == "auto" => find(0),
        Some(("auto", port)) => find(port.parse().unwrap_or_else(|_| usage())),
        _ => args[1].clone(),
    };
    let endpoint = CString::new(endpoint).unwrap();

    let (mut denied, mut err) = (0, null_mut());
    let t = Instant::now();
    let session =
        unsafe { mwrp_session_connect(endpoint.as_ptr(), pairing.as_ptr(), pairing.len(), &mut denied, &mut err) };
    let ms = t.elapsed().as_millis();
    if session.is_null() {
        eprintln!("open FAILED after {ms} ms (permission_denied={denied}): {}", take(err));
        exit(1);
    }
    println!("open OK in {ms} ms");

    let mut ok = 0;
    for i in 0..reads {
        if i > 0 {
            std::thread::sleep(Duration::from_secs(gap));
        }
        let (mut out, mut len) = (null_mut(), 0);
        let t = Instant::now();
        let rc = unsafe { mwrp_session_read(session, &mut out, &mut len, &mut err) };
        let ms = t.elapsed().as_millis();
        if rc != 0 {
            println!("read {} FAILED in {ms} ms: {}", i + 1, take(err));
            continue;
        }
        let d: plist::Dictionary =
            plist::from_bytes(unsafe { std::slice::from_raw_parts(out, len) }).expect("xml plist");
        unsafe { mwrp_free_bytes(out, len) };
        let bd = d.get("BatteryData").and_then(|v| v.as_dictionary()).cloned().unwrap_or_default();
        let (raw, max) = (int(&bd, "AppleRawCurrentCapacity"), int(&bd, "AppleRawMaxCapacity"));
        let pct = match (raw, max) {
            (Some(r), Some(m)) if m > 0 => format!("{:.2}", r as f64 * 100.0 / m as f64),
            _ => "?".into(),
        };
        println!(
            "read {} OK in {ms} ms keys={} bytes={len} | CurrentCapacity={:?}% precise={pct}% mAh={:?}/{:?} TrueRemaining={:?} V={:?}mV I={:?}mA BatteryPower={:?}mW IsCharging={:?} UpdateTime={:?}",
            i + 1,
            d.len(),
            int(&d, "CurrentCapacity"),
            raw,
            max,
            int(&bd, "TrueRemainingCapacity"),
            int(&d, "Voltage"),
            int(&d, "InstantAmperage"),
            int(&bd, "BatteryPower"),
            d.get("IsCharging").and_then(|v| v.as_boolean()),
            int(&d, "UpdateTime"),
        );
        ok += 1;
    }
    unsafe { mwrp_session_close(session) };
    println!("closed; {ok}/{reads} reads OK");
    exit(if ok == reads { 0 } else { 1 });
}
