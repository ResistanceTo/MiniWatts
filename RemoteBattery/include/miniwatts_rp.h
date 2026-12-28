#ifndef MINIWATTS_RP_H
#define MINIWATTS_RP_H

// C API of RemoteBattery/ (Rust, libminiwatts_rp.a).
// Every call is blocking — call from a background queue, never the main thread.
// Error strings are UTF-8, human readable, and must be freed with mwrp_free_string.

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MWRPSession MWRPSession;

/// Connects (RP pair-verify → tunnel → RSD → diagnostics_relay). `endpoint` is "host:port",
/// `pairing` the Remote Pairing plist bytes. Returns NULL and sets *err on failure.
MWRPSession *_Nullable mwrp_session_open(const char *_Nonnull endpoint,
                                         const uint8_t *_Nonnull pairing,
                                         size_t pairing_len,
                                         char *_Nullable *_Nullable err);

/// Reads IOPMPowerSource as an XML plist. 0 on success (*out / *out_len set, free with
/// mwrp_free_bytes), -1 on failure (*err set). After a failure the connection is closed and
/// the next call reconnects.
int32_t mwrp_session_read(MWRPSession *_Nonnull session,
                          uint8_t *_Nullable *_Nonnull out,
                          size_t *_Nonnull out_len,
                          char *_Nullable *_Nullable err);

/// 1 when the session holds a live connection that the next read will reuse.
int32_t mwrp_session_is_connected(const MWRPSession *_Nullable session);

void mwrp_session_close(MWRPSession *_Nullable session);

/// Finds the Remote Pairing endpoint: `preferred_port` (0 for none) through each host of
/// the comma-separated `hosts`, then — if `allow_scan` — every port from 49152 up
/// listening on 127.0.0.1, checked through the hosts with an RPPairing hello. Returns
/// "host:port" (free with mwrp_free_string) or NULL with *err set. Blocking; a scan takes
/// about two seconds.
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
