#include <stdint.h>
#include <stddef.h>
typedef struct SIPairCancel SIPairCancel;
typedef void (*SIPairReadyCb)(void *ctx,
                              const char *service_id,
                              uint16_t port,
                              const char *const *txt_keys,
                              const char *const *txt_vals,
                              size_t txt_count);

// Fires with the PIN the user must confirm in Developer Mode settings, and with
// "" when the one typed there was wrong: the host goes on waiting, and fires
// again with a new PIN once the device asks for one.
typedef void (*SIPairPinCb)(const char *pin, void *ctx);

// Result of a pairing run. All char* fields are heap-allocated; release the
// whole struct with si_pairing_result_free().
typedef struct {
    char *error;
    char *device_name;
    char *device_model;
    char *device_udid;
    char *pairing_file_path;
    char *host_alt_irk_hex;
    // The address the device connected from: its IP on this network.
    char *device_address;
} SIPairResult;

// Stops one si_pairing_run_host call from another thread.
typedef struct SIPairCancel SIPairCancel;

// Run the RPPairing host. BLOCKS until a device pairs, the run fails or it's
// cancelled — run it off the main thread. `port` 0 lets the OS pick a port.
// Returns 0 once paired; 1 if pairing failed; 2 if `out` is NULL or the host
// panicked; 3 if it was cancelled through `cancel`. For 1–3, `out->error`
// says why.
// Waiting for a device to connect has no time limit (cancel ends it). Once
// one has, it has 30 s to ask for a code, and from then on 5 minutes to finish
// pairing (the user types the code into Settings); past either, it returns 1.
// The fifth wrong code in a row returns 1 too.
// `cancel` comes from si_pairing_cancel_new, or is NULL for a run nothing can
// stop.
// `host_alt_irk_hex` is the `host_alt_irk_hex` a previous successful run
// returned, or NULL/"" the first time. Passing it back keeps this host's
// identity stable, so a device that has paired before recognises it instead of
// being offered a brand-new pairing.
// `host_identifier` is the identifier a new pairing file gets, or NULL/"" to
// derive it from `name`, which gives every SideInstaller the same one. The
// device keeps one record per identifier, so pairing it under an identifier
// another host already used replaces that host's record. An existing file at
// `out_path` keeps its own identifier either way.
int32_t si_pairing_run_host(const char *bind_addr,
                            uint16_t port,
                            const char *name,
                            const char *model,
                            const char *out_path,
                            const char *host_alt_irk_hex,
                            const char *host_identifier,
                            SIPairReadyCb ready_cb,
                            SIPairPinCb pin_cb,
                            void *ctx,
                            const SIPairCancel *cancel,
                            SIPairResult *out);

// Free the heap strings inside a SIPairResult.
void si_pairing_result_free(SIPairResult *r);
SIPairCancel *si_pairing_cancel_new(void);
void si_pairing_cancel(const SIPairCancel *cancel);
void si_pairing_cancel_free(SIPairCancel *cancel);
