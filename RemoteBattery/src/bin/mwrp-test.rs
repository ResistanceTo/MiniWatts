//! Device test for the C API: open once, read N times, print a summary per read.
//!   mwrp-test HOST:PORT|auto[:PREFERRED_PORT] PAIRING_FILE [READS=3] [INTERVAL_S=5]
//! `auto` runs `mwrp_discover` over 10.7.0.1,rp.loop first (PREFERRED_PORT 0 = none).
//! Prints no pairing material — only sizes, timings and battery values.
use miniwatts_rp::*;
use std::ffi::{CStr, CString, c_char};
use std::time::{Duration, Instant};

fn take_err(e: *mut c_char) -> String {
    if e.is_null() {
        return "(no message)".into();
    }
    let s = unsafe { CStr::from_ptr(e) }.to_string_lossy().into_owned();
    mwrp_free_string(e);
    s
}

fn int(d: &plist::Dictionary, k: &str) -> Option<i64> {
    d.get(k).and_then(|v| v.as_signed_integer().or(v.as_unsigned_integer().map(|u| u as i64)))
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 3 {
        eprintln!("usage: mwrp-test HOST:PORT PAIRING_FILE [READS] [INTERVAL_S]");
        std::process::exit(2);
    }
    let reads: usize = a.get(3).and_then(|s| s.parse().ok()).unwrap_or(3);
    let gap: u64 = a.get(4).and_then(|s| s.parse().ok()).unwrap_or(5);
    let pairing = std::fs::read(&a[2]).expect("read pairing file");
    let target = if let Some(rest) = a[1].strip_prefix("auto") {
        let preferred: u16 = rest.trim_start_matches(':').parse().unwrap_or(0);
        let hosts = CString::new("10.7.0.1,rp.loop").unwrap();
        let mut err: *mut c_char = std::ptr::null_mut();
        let t = Instant::now();
        let found = mwrp_discover(hosts.as_ptr(), preferred, 1, &mut err);
        if found.is_null() {
            eprintln!("discover FAILED after {} ms: {}", t.elapsed().as_millis(), take_err(err));
            std::process::exit(1);
        }
        let ep = unsafe { CStr::from_ptr(found) }.to_string_lossy().into_owned();
        mwrp_free_string(found);
        println!("discover (preferred={preferred}) -> {ep} in {} ms", t.elapsed().as_millis());
        ep
    } else {
        a[1].clone()
    };
    let ep = CString::new(target).unwrap();

    let mut err: *mut c_char = std::ptr::null_mut();
    let t = Instant::now();
    let s = mwrp_session_open(ep.as_ptr(), pairing.as_ptr(), pairing.len(), &mut err);
    if s.is_null() {
        eprintln!("open FAILED after {:?}: {}", t.elapsed(), take_err(err));
        std::process::exit(1);
    }
    println!("open OK in {} ms", t.elapsed().as_millis());

    let mut ok = 0;
    for i in 0..reads {
        if i > 0 {
            std::thread::sleep(Duration::from_secs(gap));
        }
        let reused = mwrp_session_is_connected(s) == 1;
        let (mut out, mut len): (*mut u8, usize) = (std::ptr::null_mut(), 0);
        let t = Instant::now();
        let rc = mwrp_session_read(s, &mut out, &mut len, &mut err);
        let ms = t.elapsed().as_millis();
        if rc != 0 {
            println!("read {} FAILED in {ms} ms (reused={reused}): {}", i + 1, take_err(err));
            continue;
        }
        let bytes = unsafe { std::slice::from_raw_parts(out, len) }.to_vec();
        mwrp_free_bytes(out, len);
        let d: plist::Dictionary = plist::from_bytes(&bytes).expect("xml plist");
        let bd = d.get("BatteryData").and_then(|v| v.as_dictionary()).cloned().unwrap_or_default();
        let (raw, max) = (int(&bd, "AppleRawCurrentCapacity"), int(&bd, "AppleRawMaxCapacity"));
        let pct = match (raw, max) {
            (Some(r), Some(m)) if m > 0 => format!("{:.2}", r as f64 * 100.0 / m as f64),
            _ => "?".into(),
        };
        println!(
            "read {} OK in {ms} ms (reused_conn={reused}) keys={} bytes={len} | CurrentCapacity={:?}% precise={pct}% mAh={:?}/{:?} TrueRemaining={:?} V={:?}mV I={:?}mA BatteryPower={:?}mW IsCharging={:?} UpdateTime={:?}",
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
    mwrp_session_close(s);
    println!("closed; {ok}/{reads} reads OK");
    std::process::exit(if ok == reads { 0 } else { 1 });
}
