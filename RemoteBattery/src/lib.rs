//! MiniWatts paired battery reader.
//!
//! Connects back to the device using either a classic Lockdown record over the device's
//! own Wi-Fi address, or Remote Pairing over RSD. Both open diagnostics_relay and ask it
//! for the `IOPMPowerSource` registry entry. Inside the app sandbox that entry carries two
//! keys; through diagnostics_relay it carries the full set (raw mAh, voltage, current…).
//!
//! The Lockdown path (`lockdown`) needs no VPN. A plain connect to the phone's own lockdownd
//! port is blocked by the app sandbox, so `LoopbackTcpProvider` reaches it over lo0 with an
//! IPv4-mapped destination (see its doc comment); the whole session rides that path.
//!
//! The device refuses a Remote Pairing connection (`remote`) from itself, so the endpoint has
//! to be a loopback that brings the connection back to the phone from another address: a
//! VPN/proxy app routing it out and back in (Surge iOS's WireGuard loopback module,
//! `10.7.0.1`), or a gateway on the LAN forwarding to the phone (Surge Mac, `rp.loop`). Which
//! one is live is found by trying them (`discovery`), together with the listener's port, which
//! the system assigns and an update can change. A session connects to the endpoint it is given.
//!
//! The C API (`ffi`, and include/miniwatts_rp.h) is blocking: every session owns a private
//! tokio runtime and every call waits for work on it. A session keeps its connection between
//! reads; when a read fails the connection is dropped and the next read reconnects. Over
//! Lockdown it also answers iOS's heartbeat, which its services depend on (see `Heartbeat`).
//!
//! Only existing pairings are used. A rejected record is an error, never a pairing prompt.

mod discovery;
mod error;
mod ffi;
mod heartbeat;
mod lockdown;
mod loopback;
mod pairing;
mod remote;
mod session;
#[cfg(test)]
mod testing;

pub use ffi::*;
