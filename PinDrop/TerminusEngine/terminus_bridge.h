//
//  terminus_bridge.h
//  PinDrop — Terminus engine bridging header.
//
//  The whole kernel side of PinDrop behind a few verbs, so nothing else in
//  the app ever touches kernel memory directly:
//
//      terminus_check_support()   pre-flight gate (device + OS + offsets)
//      terminus_dry_run()         exploit once, validate offsets, tear down
//      terminus_start_session()   exploit once, keep the handle alive
//      terminus_push_coords()     cheap coordinate feed (joystick / routes)
//      terminus_teardown()        clear + krw_deinit()
//
//  Build notes:
//    • The vendored Terminus core (.m files under TerminusEngine/terminus)
//      MUST be compiled with ARC. Leave CLANG_ENABLE_OBJC_ARC = YES.
//    • Link IOKit and IOSurface, plus -lz -lcompression -lsandbox.
//    • The bridging header includes "TerminusEngine/terminus_bridge.h".
//

#ifndef terminus_bridge_h
#define terminus_bridge_h

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - Status codes

typedef enum {
    TERMINUS_OK                    = 0,
    TERMINUS_ERR_UNSUPPORTED_DEV   = 1,  // hw.machine outside the A19 targets
    TERMINUS_ERR_UNSUPPORTED_OS    = 2,  // outside the iOS 27.0–27.2.x window
    TERMINUS_ERR_NO_OFFSETS        = 3,  // manifest has no entry for this machine/build
    TERMINUS_ERR_BAD_OFFSETS       = 4,  // offset validation failed — would panic
    TERMINUS_ERR_NOT_INITIALIZED   = 5,
    TERMINUS_ERR_ALREADY_INITED    = 6,
    TERMINUS_ERR_EXPLOIT_FAILED    = 7,
    TERMINUS_ERR_IO                = 8,
    TERMINUS_ERR_NOT_IMPLEMENTED   = 9,  // Tunnel-Free delivery backend unavailable
    TERMINUS_ERR_INVALID_ARG       = 10, // bad coordinate or argument
} terminus_status_t;

/// Human-readable text for a status code. Never returns NULL.
const char *terminus_status_string(terminus_status_t status);

#pragma mark - Device identity (plain sysctls — always safe, never panic)

/// hw.machine, e.g. "iPhone18,3". NUL-terminated, truncated to bufLen.
terminus_status_t terminus_get_machine(char *buf, uint32_t bufLen);

/// kern.osproductversion, e.g. "27.2.5".
terminus_status_t terminus_get_product_version(char *buf, uint32_t bufLen);

/// kern.osversion — the exact build string, e.g. "24C65".
terminus_status_t terminus_get_osversion(char *buf, uint32_t bufLen);

#pragma mark - Offsets

/// Kernel offsets for one (machine, iOS version) pair.
///
/// The dry run reports the values the Terminus patchfinder derives for the
/// running build:
///   allproc_off  — unslid kernel virtual address of the allproc list head
///   pid_off      — struct proc -> p_pid
///   ucred_off    — struct proc_ro -> p_ucred
///   ofiles_off   — reserved: struct filedesc -> fd_ofiles (not validated yet;
///                  may be left as 0x0)
typedef struct {
    uint64_t allproc_off;
    uint64_t pid_off;
    uint64_t ucred_off;
    uint64_t ofiles_off;
} terminus_kernel_offsets_t;

#pragma mark - Engine verbs

/// Pre-flight gate. Runs *before* any exploit:
///   1. hw.machine must be a supported A19 device
///   2. kern.osproductversion must sit inside the Terminus window
///   3. the supplied offsets must be complete and plausible
/// It never touches kernel memory, so it can never panic. The real
/// validation against the patchfinder layout happens in terminus_dry_run()
/// and terminus_start_session() before anything is written.
terminus_status_t terminus_check_support(const terminus_kernel_offsets_t *offsets);

/// Dry run: exploit once, read the kernel Mach-O header through krw, report
/// the derived offsets, then immediately krw_deinit(). Confirms and reads
/// offsets on real hardware without keeping an elevated session alive.
/// Zero placeholders are accepted here so the derived values can be copied
/// into offsets.json; non-zero values must match the derived layout.
terminus_status_t terminus_dry_run(const terminus_kernel_offsets_t *offsets,
                                   char *kernelVersionOut,
                                   uint32_t kernelVersionLen);

typedef uint32_t terminus_session_t;
#define TERMINUS_NO_SESSION 0

/// True only when a real location delivery backend is linked in. Currently
/// false: the Cyanide location driver needs the Duo SpringBoard RemoteCall
/// session, which is a stub in this port.
bool terminus_delivery_available(void);

/// Full session: validate offsets, bring up krw, start location delivery.
/// Returns TERMINUS_ERR_NOT_IMPLEMENTED while terminus_delivery_available()
/// is false, before any exploit runs.
terminus_status_t terminus_start_session(const terminus_kernel_offsets_t *offsets,
                                         terminus_session_t *outSession);

/// Feed one coordinate. Cheap by design — safe to call per joystick tick or
/// route waypoint without re-running the exploit.
terminus_status_t terminus_push_coords(terminus_session_t session,
                                       double latitude,
                                       double longitude,
                                       double altitudeMeters);

/// Stop spoofing, clear simulated locations, krw_deinit(). Idempotent.
terminus_status_t terminus_teardown(terminus_session_t session);

#ifdef __cplusplus
}
#endif

#endif /* terminus_bridge_h */
