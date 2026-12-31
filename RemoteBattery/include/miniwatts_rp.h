#ifndef MINIWATTS_RP_H
#define MINIWATTS_RP_H

// C API of RemoteBattery/ (Rust, libminiwatts_rp.a).
// Every call is blocking — call from a background queue, never the main thread.
// Error strings are UTF-8, human readable, and must be freed with mwrp_free_string.
// Xcode links whatever build-ios.sh last left in lib/, which git ignores, so a function whose
// arguments change takes a new name: an old library then fails to link instead of at run time.

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MWRPSession MWRPSession;

/// Offline format check only. No network connection or pairing prompt.
#define MWRP_PAIRING_REMOTE 1
#define MWRP_PAIRING_LOCKDOWN 2
/// Returns a pairing kind above or zero for an invalid file.
int32_t mwrp_pairing_kind(const uint8_t *_Nonnull pairing, size_t len);

/// Connects to diagnostics_relay with an existing record. For Remote Pairing, `endpoint`
/// is "host:port". For Lockdown, it is the device's IPv4 Wi-Fi address without a port.
/// Returns NULL and sets *err on failure. *permission_denied is set to 1 only for an OS
/// permission denial on the direct Lockdown path, and to 0 otherwise; consumers need not
/// parse the human-readable diagnostic.
/// A session belongs to one thread at a time: never read or close it while another call on
/// it is running.
MWRPSession *_Nullable mwrp_session_connect(const char *_Nonnull endpoint,
                                            const uint8_t *_Nonnull pairing,
                                            size_t pairing_len,
                                            int32_t *_Nullable permission_denied,
                                            char *_Nullable *_Nullable err);

/// Reads IOPMPowerSource as an XML plist. 0 on success (*out / *out_len set, free with
/// mwrp_free_bytes), -1 on failure (*err set). After a failure the connection is closed and
/// the next call reconnects. Over Lockdown a connection left from an earlier read that turns
/// out to be closed is reopened within the call, which can then take up to about 70 seconds
/// when nothing answers.
int32_t mwrp_session_read(MWRPSession *_Nonnull session,
                          uint8_t *_Nullable *_Nonnull out,
                          size_t *_Nonnull out_len,
                          char *_Nullable *_Nullable err);

void mwrp_session_close(MWRPSession *_Nullable session);

/// Finds the Remote Pairing endpoint: `preferred_port` (0 for none) through each host of
/// the comma-separated `hosts`, then — if `allow_scan` — every port from 49152 up
/// listening on 127.0.0.1, checked through the hosts with an RPPairing hello. Returns
/// "host:port", with an IPv6 host in brackets (free with mwrp_free_string), or NULL with
/// *err set. Blocking; a scan takes about two seconds, and a few more when a host swallows
/// the connect.
char *_Nullable mwrp_discover(const char *_Nonnull hosts,
                              uint16_t preferred_port,
                              int32_t allow_scan,
                              char *_Nullable *_Nullable err);
void mwrp_free_bytes(uint8_t *_Nullable ptr, size_t len);
void mwrp_free_string(char *_Nullable s);

#ifdef __cplusplus
}
#endif

#endif
