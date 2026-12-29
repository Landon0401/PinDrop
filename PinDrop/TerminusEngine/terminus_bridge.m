//
//  terminus_bridge.m
//  PinDrop — Terminus engine bridge.
//
//  Wires the scaffold's C verbs to the vendored FilzaJailed27 Terminus core
//  (terminus/krw, terminus/kaslr, terminus/kpf, libgrabkernel2, partial).
//  This file is Objective-C because the core's krw API uses blocks.
//
//  What is real here:
//    • Hook 1 — device/OS identity + offset plausibility (no exploit)
//    • Hook 2 — dry run: krw_init -> read kernel header -> compare derived
//               layout with the manifest offsets -> krw_deinit
//    • Hook 5 — teardown: krw_deinit + attempt-marker cleanup
//  What is still gated:
//    • Hook 3/4 — location delivery. The Cyanide driver
//      (cyanide/tweaks/location_sim.m) is compiled in, but it needs a
//      Cyanide "Duo SpringBoard" RemoteCall session. That session
//      (cyanide/TaskRop/duo_milestone.h) is a stub in this port: every
//      krw_duo_general_* function returns failure. So delivery cannot work
//      yet, and TERMINUS_DELIVERY_BACKEND_ENABLED stays 0. Pre-flight and
//      start_session() then refuse with a clear reason instead of running
//      the exploit for a session that could not spoof.
//
//      To enable: port the real Duo session (upstream Cyanide-terminus
//      supplies cyanide/terminus/sources/krw/duo_milestone.m, about
//      580 KB) and its dependencies, then set the macro below to 1.
//

#import "terminus_bridge.h"
#import "cyanide/tweaks/location_sim.h"

#import <Foundation/Foundation.h>
#import <mach-o/loader.h>
#import <math.h>
#import <stdio.h>
#import <string.h>
#import <sys/sysctl.h>
#import <sys/time.h>
#import <sys/types.h>
#import <unistd.h>

#import "terminus/krw/krw.h"

// ---------------------------------------------------------------------------
// Tunables — change these as more devices / OS versions are ported.
// ---------------------------------------------------------------------------

/// Supported devices: the A19 family ("iPhone18," = iPhone 17 family).
#define TERMINUS_SUPPORTED_MACHINE_PREFIX "iPhone18,"

/// Terminus window: iOS 27.0 through 27.2.x.
#define TERMINUS_OS_MAJOR 27
#define TERMINUS_OS_MIN_MINOR 0
#define TERMINUS_OS_MAX_MINOR 2

/// Safety rails copied from FilzaJailed27's Terminus bridge.
#define TERMINUS_MAX_PANICS 2
#define TERMINUS_BOOT_COOLDOWN_SECONDS 90.0
#define TERMINUS_RETRY_COOLDOWN_SECONDS 45.0

/// 1 only when a real location delivery backend is linked in.
/// Keep 0 while cyanide/TaskRop/duo_milestone.h is a stub.
#ifndef TERMINUS_DELIVERY_BACKEND_ENABLED
#define TERMINUS_DELIVERY_BACKEND_ENABLED 0
#endif

#define TERMINUS_SESSION_HANDLE 1

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

static NSLock *TerminusLock(void) {
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [NSLock new];
        lock.name = @"Terminus.bridge";
    });
    return lock;
}

static BOOL gSessionLive = NO;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

static terminus_status_t sysctl_string(const char *name, char *buf, uint32_t bufLen) {
    if (buf == NULL || bufLen == 0) return TERMINUS_ERR_IO;
    buf[0] = '\0';

    int mib[16];
    size_t mlen = sizeof(mib) / sizeof(mib[0]);
    char tmp[128];
    size_t len = sizeof(tmp);

    if (sysctlnametomib(name, mib, &mlen) != 0) {
        return TERMINUS_ERR_IO;
    }
    if (sysctl(mib, (u_int)mlen, tmp, &len, NULL, 0) != 0) {
        return TERMINUS_ERR_IO;
    }

    size_t copy = (len < (size_t)bufLen) ? len : (size_t)bufLen - 1;
    memcpy(buf, tmp, copy);
    buf[copy] = '\0';
    return TERMINUS_OK;
}

/// "27.2.5" -> 27.2, compared against the window above.
static bool os_in_terminus_window(const char *productVersion) {
    int major = 0, minor = 0;
    if (sscanf(productVersion, "%d.%d", &major, &minor) != 2) {
        return false;
    }
    return major == TERMINUS_OS_MAJOR &&
           minor >= TERMINUS_OS_MIN_MINOR &&
           minor <= TERMINUS_OS_MAX_MINOR;
}

static bool machine_supported(const char *machine) {
    return strncmp(machine, TERMINUS_SUPPORTED_MACHINE_PREFIX,
                   strlen(TERMINUS_SUPPORTED_MACHINE_PREFIX)) == 0;
}

static terminus_status_t check_device_identity(void) {
    char machine[64] = {0};
    char product[32] = {0};
    terminus_status_t st = terminus_get_machine(machine, sizeof(machine));
    if (st != TERMINUS_OK) return st;
    if (!machine_supported(machine)) return TERMINUS_ERR_UNSUPPORTED_DEV;

    st = terminus_get_product_version(product, sizeof(product));
    if (st != TERMINUS_OK) return st;
    if (!os_in_terminus_window(product)) return TERMINUS_ERR_UNSUPPORTED_OS;
    return TERMINUS_OK;
}

/// Plausibility gate for the manifest values. This is deliberately cheap and
/// does not read kernel memory. Zero / tiny values mean the entry still has
/// placeholders, so the Tunnel-Free toggle stays off.
static bool offsets_look_sane(const terminus_kernel_offsets_t *o) {
    if (o == NULL) return false;
    // allproc_off is an unslid kernel virtual address.
    if (o->allproc_off < 0xffff000000000000ULL) return false;
    if (o->pid_off == 0 || o->pid_off >= 0x4000) return false;
    if (o->ucred_off == 0 || o->ucred_off >= 0x4000) return false;
    if (o->ofiles_off >= 0x4000) return false; // 0 is allowed (reserved)
    return true;
}

/// Compares the manifest against the layout the patchfinder derived for the
/// running build. Zero manifest fields are ignored (dry-run placeholder mode).
static terminus_status_t compare_offsets_with_layout(const terminus_kernel_offsets_t *o,
                                                     const KRWProcessLayout *layout,
                                                     NSMutableString *detail) {
    BOOL mismatch = NO;
    if (o->allproc_off != 0 && o->allproc_off != layout->allproc) {
        mismatch = YES;
        [detail appendFormat:@"allproc_off 0x%llx != derived 0x%llx; ",
            (unsigned long long)o->allproc_off, (unsigned long long)layout->allproc];
    }
    if (o->pid_off != 0 && o->pid_off != layout->procPidOffset) {
        mismatch = YES;
        [detail appendFormat:@"pid_off 0x%llx != derived 0x%x; ",
            (unsigned long long)o->pid_off, layout->procPidOffset];
    }
    if (o->ucred_off != 0 && o->ucred_off != layout->procROCredOffset) {
        mismatch = YES;
        [detail appendFormat:@"ucred_off 0x%llx != derived 0x%x; ",
            (unsigned long long)o->ucred_off, layout->procROCredOffset];
    }
    return mismatch ? TERMINUS_ERR_BAD_OFFSETS : TERMINUS_OK;
}

static void copy_text(NSString *text, char *out, uint32_t outLen) {
    if (out == NULL || outLen == 0) return;
    const char *utf8 = (text ?: @"").UTF8String;
    snprintf(out, outLen, "%s", utf8 ?: "");
}

// ---------------------------------------------------------------------------
// Panic guard — a run that takes the device down never reaches cleanup, so
// its marker survives into the next boot. Two restarts in a row disable the
// exploit until Documents/.terminus_attempts is deleted.
// ---------------------------------------------------------------------------

static NSString *documents_file(NSString *name) {
    NSURL *docs = [NSFileManager.defaultManager
        URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return [[docs URLByAppendingPathComponent:name] path];
}

static NSString *boot_identity(void) {
    char buf[128] = {0};
    if (sysctl_string("kern.bootsessionuuid", buf, sizeof(buf)) == TERMINUS_OK && buf[0]) {
        return [NSString stringWithUTF8String:buf];
    }
    struct timeval boot = {0};
    size_t size = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &size, NULL, 0) != 0) return nil;
    return [NSString stringWithFormat:@"boot-%ld", (long)boot.tv_sec];
}

static double seconds_since_boot(void) {
    struct timeval boot = {0};
    size_t size = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &size, NULL, 0) != 0 || boot.tv_sec <= 0) {
        return 1e9;
    }
    return [[NSDate date] timeIntervalSince1970] - (double)boot.tv_sec;
}

static NSString *build_stamp(void) {
    NSString *stamp = @(__DATE__ " " __TIME__);
    return [stamp stringByReplacingOccurrencesOfString:@" " withString:@"_"];
}

/// Arms the attempt marker. Returns OK or an error with *reason set.
static terminus_status_t arm_exploit(NSString **reason) {
    @synchronized ([NSFileManager class]) {
        NSString *path = documents_file(@".terminus_attempts");
        NSString *stamp = build_stamp();
        NSString *boot = boot_identity() ?: @"-";

        NSString *saved = [NSString stringWithContentsOfFile:path
                                                    encoding:NSUTF8StringEncoding
                                                       error:nil];
        NSArray<NSString *> *fields = @[];
        if (saved.length) {
            NSString *trimmed = [saved stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet];
            fields = [trimmed componentsSeparatedByString:@" "];
        }
        NSInteger panics = 0;
        if (fields.count == 3 && [fields[1] isEqualToString:stamp]) {
            panics = fields[0].integerValue +
                ([fields[2] isEqualToString:boot] ? 0 : 1);
        }
        if (panics >= TERMINUS_MAX_PANICS) {
            if (reason) {
                *reason = [NSString stringWithFormat:
                    @"device restarted during the Terminus exploit %ld times in a row; "
                    @"delete Documents/.terminus_attempts to try again", (long)panics];
            }
            return TERMINUS_ERR_EXPLOIT_FAILED;
        }

        NSDate *lastStart = [[NSFileManager.defaultManager
            attributesOfItemAtPath:path error:nil] fileModificationDate];
        if (lastStart) {
            double sinceLast = -lastStart.timeIntervalSinceNow;
            if (sinceLast >= 0 && sinceLast < TERMINUS_RETRY_COOLDOWN_SECONDS) {
                usleep((useconds_t)((TERMINUS_RETRY_COOLDOWN_SECONDS - sinceLast) * 1e6));
            }
        }
        double sinceBoot = seconds_since_boot();
        if (sinceBoot < TERMINUS_BOOT_COOLDOWN_SECONDS) {
            usleep((useconds_t)((TERMINUS_BOOT_COOLDOWN_SECONDS - sinceBoot) * 1e6));
        }

        NSString *record = [NSString stringWithFormat:@"%ld %@ %@\n",
            (long)panics, stamp, boot];
        [record writeToFile:path atomically:YES
                   encoding:NSUTF8StringEncoding error:nil];
        return TERMINUS_OK;
    }
}

static void disarm_exploit(void) {
    @synchronized ([NSFileManager class]) {
        [NSFileManager.defaultManager removeItemAtPath:documents_file(@".terminus_attempts")
                                                 error:nil];
    }
}

// ---------------------------------------------------------------------------
// Status strings
// ---------------------------------------------------------------------------

const char *terminus_status_string(terminus_status_t status) {
    switch (status) {
        case TERMINUS_OK:                    return "OK";
        case TERMINUS_ERR_UNSUPPORTED_DEV:   return "unsupported device";
        case TERMINUS_ERR_UNSUPPORTED_OS:    return "iOS version outside the Terminus window";
        case TERMINUS_ERR_NO_OFFSETS:        return "no published offsets for this device/build";
        case TERMINUS_ERR_BAD_OFFSETS:       return "offset validation failed";
        case TERMINUS_ERR_NOT_INITIALIZED:   return "no live Terminus session";
        case TERMINUS_ERR_ALREADY_INITED:    return "a Terminus session is already live";
        case TERMINUS_ERR_EXPLOIT_FAILED:    return "exploit failed";
        case TERMINUS_ERR_IO:                return "sysctl/kernel read error";
        case TERMINUS_ERR_NOT_IMPLEMENTED:   return "Tunnel-Free location delivery is not available in this build";
        case TERMINUS_ERR_INVALID_ARG:       return "invalid coordinate or argument";
    }
    return "unknown Terminus error";
}

// ---------------------------------------------------------------------------
// Device identity — plain sysctls, always safe.
// ---------------------------------------------------------------------------

terminus_status_t terminus_get_machine(char *buf, uint32_t bufLen) {
    return sysctl_string("hw.machine", buf, bufLen);
}

terminus_status_t terminus_get_product_version(char *buf, uint32_t bufLen) {
    return sysctl_string("kern.osproductversion", buf, bufLen);
}

terminus_status_t terminus_get_osversion(char *buf, uint32_t bufLen) {
    return sysctl_string("kern.osversion", buf, bufLen);
}

// ---------------------------------------------------------------------------
// VENDOR HOOKS 3/4/5 — location delivery.
//
// The driver is Cyanide's location_sim: it opens a RemoteCall session into
// locationd and drives CLSimulationManager there (appendSimulatedLocation:,
// flush, startLocationSimulation). On iOS 27 Cyanide's only RemoteCall
// transport is the Duo SpringBoard general session, and that session is a
// stub in this port. The driver therefore cannot reach locationd yet.
//
// Keep TERMINUS_DELIVERY_BACKEND_ENABLED at 0 until the Duo session is real.
// That makes the pre-flight gate and start_session() fail early, before the
// exploit, with a clear reason.
// ---------------------------------------------------------------------------

/// Cheap pre-check: YES only when a real delivery backend is compiled in.
bool terminus_delivery_available(void) {
    return TERMINUS_DELIVERY_BACKEND_ENABLED ? true : false;
}

static BOOL TerminusDeliveryAvailable(void) {
    return terminus_delivery_available() ? YES : NO;
}

/// Called with the krw session already validated and live.
static terminus_status_t TerminusDeliveryStart(void) {
#if TERMINUS_DELIVERY_BACKEND_ENABLED
    return TERMINUS_OK;
#else
    return TERMINUS_ERR_NOT_IMPLEMENTED;
#endif
}

/// Called per coordinate push through the live session.
static terminus_status_t TerminusDeliveryPush(double latitude,
                                              double longitude,
                                              double altitudeMeters) {
#if TERMINUS_DELIVERY_BACKEND_ENABLED
    // RemoteCall looks the target up by process name, not by bundle ID.
    LocationSimConfig config = {
        .latitude = latitude,
        .longitude = longitude,
        .altitude = altitudeMeters,
        .horizontalAccuracy = 5.0,
        .verticalAccuracy = 5.0,
        .hostProcess = "locationd",
        .launchHost = false,
    };
    BOOL applied = locationsim_apply_static(&config) ? YES : NO;
    if (!applied) {
        NSLog(@"[Terminus] locationd delivery failed (%.6f, %.6f)", latitude, longitude);
        return TERMINUS_ERR_EXPLOIT_FAILED;
    }
    return TERMINUS_OK;
#else
    (void)latitude; (void)longitude; (void)altitudeMeters;
    NSLog(@"[Terminus] push refused: no location delivery backend linked in");
    return TERMINUS_ERR_NOT_IMPLEMENTED;
#endif
}

/// Called during teardown before krw_deinit().
static void TerminusDeliveryStop(void) {
#if TERMINUS_DELIVERY_BACKEND_ENABLED
    locationsim_stop("locationd", false);
#endif
}

// ---------------------------------------------------------------------------
// Engine verbs
// ---------------------------------------------------------------------------

terminus_status_t terminus_check_support(const terminus_kernel_offsets_t *offsets) {
    terminus_status_t st = check_device_identity();
    if (st != TERMINUS_OK) return st;

    if (offsets == NULL) {
        return TERMINUS_ERR_NO_OFFSETS;
    }

    // VENDOR HOOK 1 — offset gate.
    // Pre-flight never exploits, so it cannot read kernel memory. It rejects
    // missing/placeholder/implausible values; the real check is the
    // patchfinder comparison in terminus_dry_run() and
    // terminus_start_session(), done before any kernel write.
    if (!offsets_look_sane(offsets)) {
        return TERMINUS_ERR_BAD_OFFSETS;
    }

    // No delivery backend means the Tunnel-Free toggle must stay off, with
    // this reason, instead of letting a run start and fail after the exploit.
    if (!TerminusDeliveryAvailable()) {
        return TERMINUS_ERR_NOT_IMPLEMENTED;
    }
    return TERMINUS_OK;
}

terminus_status_t terminus_dry_run(const terminus_kernel_offsets_t *offsets,
                                   char *kernelVersionOut,
                                   uint32_t kernelVersionLen) {
    if (kernelVersionOut && kernelVersionLen) kernelVersionOut[0] = '\0';

    terminus_status_t st = check_device_identity();
    if (st != TERMINUS_OK) {
        copy_text([NSString stringWithUTF8String:terminus_status_string(st)],
                  kernelVersionOut, kernelVersionLen);
        return st;
    }
    if (offsets == NULL) {
        copy_text(@"no offsets supplied", kernelVersionOut, kernelVersionLen);
        return TERMINUS_ERR_NO_OFFSETS;
    }

    [TerminusLock() lock];
    if (gSessionLive) {
        [TerminusLock() unlock];
        copy_text(@"a Terminus session is already live", kernelVersionOut, kernelVersionLen);
        return TERMINUS_ERR_ALREADY_INITED;
    }

    NSString *armReason = nil;
    st = arm_exploit(&armReason);
    if (st != TERMINUS_OK) {
        [TerminusLock() unlock];
        copy_text(armReason ?: @"exploit is cooling down", kernelVersionOut, kernelVersionLen);
        return st;
    }

    // VENDOR HOOK 2 — the dry run: krw_init (downloads/derives the exact
    // kernelcache, resolves KASLR, brings up ANE read/write), verify the
    // kernel header with krw_kreadbuf, compare the patchfinder layout with
    // the manifest, then krw_deinit().
    terminus_status_t result = TERMINUS_OK;
    NSString *summary = nil;

    krw_log_block_t logger = ^(NSString *line) {
        NSLog(@"[Terminus] %@", line);
    };
    int rc = krw_init(logger);
    if (rc == KRWStatusSlideStaged) {
        rc = krw_init(logger);
    }

    if (rc != KRWStatusOK) {
        summary = [NSString stringWithFormat:@"krw_init failed (%d): %@",
            rc, krw_last_error() ?: @"unknown error"];
        result = TERMINUS_ERR_EXPLOIT_FAILED;
    } else {
        KRWInfo info = krw_info();
        KRWProcessLayout layout;
        memset(&layout, 0, sizeof(layout));
        BOOL haveLayout = krw_process_layout(&layout);
        uint32_t magic = 0;
        int readStatus = krw_kreadbuf(info.kernelBase, &magic, sizeof(magic));

        NSMutableString *text = [NSMutableString string];
        [text appendFormat:@"kernel_base=0x%llx slide=0x%llx ",
            (unsigned long long)info.kernelBase, (unsigned long long)info.kernelSlide];

        if (readStatus != KRWStatusOK) {
            [text appendFormat:@"krw read failed (%d): %@",
                readStatus, krw_last_error() ?: @"unknown error"];
            result = TERMINUS_ERR_IO;
        } else if (magic != MH_MAGIC_64) {
            [text appendFormat:@"unexpected kernel header magic 0x%08x", magic];
            result = TERMINUS_ERR_BAD_OFFSETS;
        } else {
            [text appendFormat:@"macho_magic=0x%08x ", magic];
            if (haveLayout) {
                [text appendFormat:@"allproc=0x%llx pid_off=0x%x ucred_off=0x%x",
                    (unsigned long long)layout.allproc,
                    layout.procPidOffset, layout.procROCredOffset];
                NSMutableString *detail = [NSMutableString string];
                terminus_status_t cmp = compare_offsets_with_layout(offsets, &layout, detail);
                if (cmp != TERMINUS_OK) {
                    [text appendFormat:@" | offset mismatch: %@", detail];
                    result = cmp;
                } else if (offsets->allproc_off == 0 && offsets->pid_off == 0 &&
                           offsets->ucred_off == 0) {
                    [text appendString:@" | placeholders present: copy these values into offsets.json"];
                } else {
                    [text appendString:@" | offsets validated"];
                }
            } else {
                [text appendString:@"process layout unavailable from patchfinder"];
                result = TERMINUS_ERR_BAD_OFFSETS;
            }
        }

        int closed = krw_deinit();
        if (closed != KRWStatusOK) {
            [text appendFormat:@" | krw_deinit failed (%d): %@",
                closed, krw_last_error() ?: @"unknown error"];
            if (result == TERMINUS_OK) result = TERMINUS_ERR_IO;
        }
        summary = text;
    }

    disarm_exploit();
    copy_text(summary, kernelVersionOut, kernelVersionLen);
    [TerminusLock() unlock];
    return result;
}

terminus_status_t terminus_start_session(const terminus_kernel_offsets_t *offsets,
                                         terminus_session_t *outSession) {
    if (outSession == NULL) {
        return TERMINUS_ERR_INVALID_ARG;
    }
    *outSession = TERMINUS_NO_SESSION;

    terminus_status_t st = check_device_identity();
    if (st != TERMINUS_OK) return st;
    if (offsets == NULL) return TERMINUS_ERR_NO_OFFSETS;
    if (!offsets_look_sane(offsets)) return TERMINUS_ERR_BAD_OFFSETS;

    // VENDOR HOOK 3 gate: do not exploit for a session that has no way to
    // deliver a location. Remove this gate once the delivery backend is real
    // (TERMINUS_DELIVERY_BACKEND_ENABLED = 1).
    if (!TerminusDeliveryAvailable()) {
        return TERMINUS_ERR_NOT_IMPLEMENTED;
    }

    [TerminusLock() lock];
    if (gSessionLive) {
        [TerminusLock() unlock];
        return TERMINUS_ERR_ALREADY_INITED;
    }

    NSString *armReason = nil;
    st = arm_exploit(&armReason);
    if (st != TERMINUS_OK) {
        [TerminusLock() unlock];
        return st;
    }

    krw_log_block_t logger = ^(NSString *line) {
        NSLog(@"[Terminus] %@", line);
    };
    int rc = krw_init(logger);
    if (rc == KRWStatusSlideStaged) {
        rc = krw_init(logger);
    }
    if (rc != KRWStatusOK) {
        NSLog(@"[Terminus] start krw_init failed (%d): %@", rc, krw_last_error());
        disarm_exploit();
        [TerminusLock() unlock];
        return TERMINUS_ERR_EXPLOIT_FAILED;
    }

    KRWProcessLayout layout;
    memset(&layout, 0, sizeof(layout));
    if (!krw_process_layout(&layout)) {
        krw_deinit();
        disarm_exploit();
        [TerminusLock() unlock];
        return TERMINUS_ERR_BAD_OFFSETS;
    }
    NSMutableString *detail = [NSMutableString string];
    if (compare_offsets_with_layout(offsets, &layout, detail) != TERMINUS_OK) {
        NSLog(@"[Terminus] start offset mismatch: %@", detail);
        krw_deinit();
        disarm_exploit();
        [TerminusLock() unlock];
        return TERMINUS_ERR_BAD_OFFSETS;
    }

    // VENDOR HOOK 3 — session start. krw is live and the offsets match.
    terminus_status_t delivery = TerminusDeliveryStart();
    if (delivery != TERMINUS_OK) {
        krw_deinit();
        disarm_exploit();
        [TerminusLock() unlock];
        return delivery;
    }

    gSessionLive = YES;
    *outSession = TERMINUS_SESSION_HANDLE;
    [TerminusLock() unlock];
    return TERMINUS_OK;
}

terminus_status_t terminus_push_coords(terminus_session_t session,
                                       double latitude,
                                       double longitude,
                                       double altitudeMeters) {
    if (session == TERMINUS_NO_SESSION) {
        return TERMINUS_ERR_NOT_INITIALIZED;
    }

    [TerminusLock() lock];
    BOOL live = gSessionLive && session == TERMINUS_SESSION_HANDLE;
    [TerminusLock() unlock];
    if (!live) {
        return TERMINUS_ERR_NOT_INITIALIZED;
    }

    if (!isfinite(latitude) || !isfinite(longitude) || !isfinite(altitudeMeters) ||
        latitude < -90.0 || latitude > 90.0 ||
        longitude < -180.0 || longitude > 180.0) {
        return TERMINUS_ERR_INVALID_ARG;
    }

    // VENDOR HOOK 4 — deliver the coordinate through the live session.
    return TerminusDeliveryPush(latitude, longitude, altitudeMeters);
}

terminus_status_t terminus_teardown(terminus_session_t session) {
    if (session == TERMINUS_NO_SESSION) {
        return TERMINUS_ERR_NOT_INITIALIZED;
    }

    [TerminusLock() lock];
    if (!gSessionLive || session != TERMINUS_SESSION_HANDLE) {
        // Already torn down: keep teardown idempotent.
        [TerminusLock() unlock];
        return TERMINUS_OK;
    }

    // VENDOR HOOK 5 — clear simulated locations, then krw_deinit().
    TerminusDeliveryStop();
    int rc = krw_deinit();
    gSessionLive = NO;
    disarm_exploit();
    [TerminusLock() unlock];

    if (rc != KRWStatusOK) {
        NSLog(@"[Terminus] krw_deinit failed (%d): %@", rc, krw_last_error());
        return TERMINUS_ERR_IO;
    }
    return TERMINUS_OK;
}
