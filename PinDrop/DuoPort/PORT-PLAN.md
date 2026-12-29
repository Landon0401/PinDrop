# Duo RemoteCall port plan

Status: started 2026-12-29. This folder compiles as a separate static library
(`TerminusDuo`). It is **not linked into the app**, and Tunnel-Free delivery is
still gated off. A failure in the `Build Duo engine` CI step does not affect the
installable `.ipa`.

## Why this exists

Tunnel-Free location needs CoreLocation simulation inside `locationd`. The only
working transport on iOS 27 is Cyanide's "Duo" SpringBoard RemoteCall session.
The earlier port stubbed it out (`cyanide/TaskRop/duo_milestone.h`), so delivery
could never work. This folder vendors the real implementation.

## Source

`kolbicz/Cyanide-terminus` (GPL-3.0), downloaded 2026-12-29. Layout is kept
close to upstream so relative includes work:

- `terminus/` — Terminus core: `sources/krw` (including the real
  `duo_milestone.m`, `duo_worker_io.m`, `rc_layout.m`), `sources/kaslr`,
  `third_party/libgrabkernel2`, `third_party/partial`, `resources/*.hwx`,
  licenses.
- `kexploit/` — Cyanide kernel exploit + `terminus_backend`, offsets.
- `TaskRop/` — `RemoteCall.m`, exception/thread/VM helpers.
- `tweaks/` — `location_sim.m` (the CoreLocation driver) and `remote_objc.m`.
- `utils/` — process, file, telemetry helpers used by the above.
- `LogTextView.h`, `SettingsViewController.h` — no-op stand-ins for app UI
  hooks, same as the existing `TerminusEngine/cyanide` stubs.

## Hard parts (read before you code)

1. **Two processes.** `duo_worker_io.h` connects to a foreground worker process.
   The worker must be the same app binary launched with a token/args, and must
   serve `RCDuoWorkerIORead/Write/TROBegin`. The app must pass
   `--rc-token <token>` to both processes. This entry mode does not exist in
   PinDrop yet. See upstream `AppDelegate.m` / `SceneDelegate.m` for how Cyanide
   starts it.
2. **Core generation mismatch.** The real Duo file expects the *new* Terminus
   core API in `terminus/sources/krw` (`krw_private.h`: `krw_pid_hash_descriptor`,
   `krw_remotecall_stack_layout`, `krw_uses_socket_carrier`, bulk sessions).
   The app currently builds the FilzaJailed27 core, which has a different API
   (`krw_process_layout`, static target profiles). The library therefore builds
   against its own vendored core. Long term, either the app switches to this
   core or the bridge keeps both.
3. **Exact build support.** The Duo layout table is exact device and build.
   A row for `iPhone18,3` / `24B5099f` (iOS 27.2 beta 3) was derived on
   2026-12-29 with `tools/terminus/rcfinder` from the two Apple kernelcaches:
   beta 3 `sha256 762e9947…ceeb826` and 24B119 `sha256 0046b5a3…4ed5ac9`.
   Only the three globals differ from the 24B119 row; every typed layout field
   matched. The row is marked unverified. Test with reads before any write.
   `krw_duo_remotecall_milestone_is_supported()` still rejects every other pair.
4. **Panic risk.** Duo parks a SpringBoard thread and rotates `threads_ro`.
   A wrong call can panic the phone. Test only on the spare device, and keep
   the existing attempt marker/cooldown rails.

## Plan

1. (done) Vendor sources and add the `TerminusDuo` compile target.
2. Get the library to compile in CI; fix missing app-glue headers one by one.
3. Add a C facade (`duo_bridge.h/.m`) exposing only: `duo_available()`,
   `duo_start()`, `duo_push()`, `duo_stop()`, and `duo_worker_main(argc, argv)`.
4. Add the worker launch mode to the app (`--rc-token`, socket path), and keep
   it alive while a session is active.
5. Switch `terminus_bridge.m` delivery hooks to the facade. Keep
   `TERMINUS_DELIVERY_BACKEND_ENABLED 0` until the device test passes.
6. Device test order: supported-build probe → `duo_available()` →
   `duo_remotecall_getpid()` → location_sim apply → Maps.
7. Only then enable the toggle and remove the gate.

## Do not

- Do not link this library into the app before step 5; duplicate symbols with
  the existing engine will break the build.
- Do not flip `TERMINUS_DELIVERY_BACKEND_ENABLED` to 1 on a guess.
