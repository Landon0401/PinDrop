# AI handoff — PinDrop × Terminus integration

Date: 2026-12-28, updated 2026-12-29. Read this before you change anything.

## 2026-12-29 update — read first

Origin `feat/terminus-backend` is now at `a846b10` (5 commits ahead of `main`,
CI green). That commit added a large `PinDrop/TerminusEngine/cyanide/` port
and set `TerminusDeliveryAvailable()` to YES, so the app ran the exploit and
then failed at the first coordinate push.

The port is not complete. These files are stubs:

- `cyanide/TaskRop/duo_milestone.h` — every `krw_duo_general_*` function
  returns failure/0. This is the Duo SpringBoard RemoteCall session, the only
  RemoteCall transport on iOS 27. Without it the location driver cannot reach
  locationd.
- `cyanide/kexploit/duo_milestone.h` — `KRWDuoRemoteCallOffsetsForCurrentTarget()`
  returns NULL.
- `cyanide/LogTextView.h` and `cyanide/SettingsViewController.h` — no-op.

Therefore Tunnel-Free spoofing cannot work yet. The bridge now sets
`TERMINUS_DELIVERY_BACKEND_ENABLED` to 0, exposes
`terminus_delivery_available()`, and makes `terminus_check_support()` and
`terminus_start_session()` refuse early with "Tunnel-Free location delivery is
not available in this build". The enabled path (macro = 1) is also corrected to
target `locationd` (process name, not the bundle ID) and to report
`TERMINUS_ERR_EXPLOIT_FAILED` when a push fails.

Real remaining work: port the Duo session and its dependencies from upstream
`kolbicz/Cyanide-terminus` (`Cyanide/terminus/sources/krw/duo_milestone.m` is
about 584 KB, plus `rc_layout`, `target`, `transport`, `duo_worker_io`), then
flip the macro to 1 and test on the device. Do not flip it before that.


## 1. Goal

Add a second location engine to the PinDrop iOS app (repo
`Landon0401/PinDrop`): "Tunnel-Free Mode" using the Terminus kernel exploit
instead of the existing DVT tunnel + LocalDevVPN. The user's original
scaffold is at `C:\Users\yash\PinDrop-Terminus-Integration` (do not edit it).

## 2. Where the work lives

- Workspace repo: `<workspace>/PinDrop` (git repo, remote
  `https://github.com/Landon0401/PinDrop.git`).
- Branch: `feat/terminus-backend` (created from `main`, commit `31d2df2`).
- **Nothing is committed or pushed yet.** All changes are uncommitted in the
  working tree. The user must do `git add -A && git commit && git push -u
  origin feat/terminus-backend` when ready.
- App sources now live in `PinDrop/PinDrop/` in git (extracted from
  `PinDrop v0.2.zip`). The two old zip files are still at repo root, unused
  by CI now.
- User-facing plain-language guide: `PinDrop/PinDrop/HOW-TO.md`.

## 3. What was done

### App / Swift

- `PinDrop/PinDrop/Spoofing/LocationSpoofProvider.swift`
  - `SpoofMode`, `LocationSpoofError`, `terminus_status_t` helpers, and the
    `LocationSpoofProvider` protocol. Added `lastStopError` to the protocol
    (default nil via extension).
- `PinDrop/PinDrop/Spoofing/DVTSpoofProvider.swift`
  - Real Standard Mode provider. Wraps `Device` (defined in `Spoofer.swift`)
    on its own serial queue. Maps errors to `LocationSpoofError`, keeps
    `isRunning` true when stop is not confirmed so retry works, and exposes
    `test()` for the Connect tab.
- `PinDrop/PinDrop/Spoofing/SpoofCoordinator.swift`
  - Owns both providers and the selected mode. Publishes
    `terminusAvailable` / `terminusReason`. `start` throws; `stop()` returns
    `Bool` and exposes `lastStopError`. Falls back to `.standard` if the gate
    closes. `appWillTerminate()` exists but is not wired to anything.
- `PinDrop/PinDrop/Spoofing/TerminusSpoofProvider.swift`
  - Pre-flight: reads `hw.machine`, `kern.osproductversion`, `kern.osversion`
    via C sysctls, loads manifest, matches entry, calls
    `terminus_check_support()` on a background serial queue.
  - `dryRun()` is async and also runs on that queue. It calls
    `terminus_dry_run()`. Accepts placeholder offsets.
  - `start` / `update` / `stop` call the C bridge on the same serial queue.
  - `deinit` tears down a live session asynchronously.
- `PinDrop/PinDrop/Spoofing/TerminusOffsetManifest.swift`
  - Codable manifest with snake_case conversion. **Fixed** scaffold bug:
    C struct initializer labels are `allproc_off:` etc. (C fields keep
    snake_case in Swift, as `sockaddr_in.sin_family` shows).
  - `HexOffset` decodes `"0x…"` or integer.
  - Matcher: exact `verified_builds` wins, else first `os_versions` match on
    `major.minor`.
  - `TerminusOffsetManifestStore` fetches
    `https://raw.githubusercontent.com/Landon0401/PinDrop/main/offsets.json`
    and falls back to bundled `offsets.json`. **Added**
    `supportedManifestVersion = 1`; any other `manifest_version` is ignored.
- `PinDrop/PinDrop/App/Spoofer.swift`
  - Now uses `SpoofCoordinator` for both modes instead of its own `Device` /
    queue. `Device` class itself is unchanged. Tunnel-Free path: first tick
    calls `coordinator.start`, later ticks call `updateCoordinate`; failure
    stops the run (no per-second exploit retry) and sets status
    `"Terminus failed: …"`. Standard path keeps old retry/stop-confirmation
    behaviour. Added `refreshAvailability()`, `selectMode(_:)`,
    `runTerminusDryRun()`, and published `mode`, `terminusAvailable`,
    `terminusReason`, `dryRunning`, `dryRunResult`.
- `PinDrop/PinDrop/App/Screens.swift` — Settings › **Engine** section: the
  "Tunnel-Free Mode (Terminus)" toggle (disabled when unavailable or while
  spoofing; shows note + reason) and the **Terminus dry run** button + result
  text.
- `PinDrop/PinDrop/App/PinDropApp.swift` — RootView has
  `.task { await spoofer.refreshAvailability() }`.
- `PinDrop/PinDrop/App/PinDrop-Bridging-Header.h` — includes
  `"TerminusEngine/terminus_bridge.h"`.

### C/ObjC bridge and vendored core

- `PinDrop/PinDrop/TerminusEngine/terminus_bridge.h` — scaffold API, plus:
  - declared `terminus_status_string` (scaffold Swift used it but header
    lacked it);
  - added status codes `TERMINUS_ERR_NOT_IMPLEMENTED = 9`,
    `TERMINUS_ERR_INVALID_ARG = 10`;
  - documented offset semantics (see §4).
- `PinDrop/PinDrop/TerminusEngine/terminus_bridge.m` — **replaces the
  scaffold `.c` file**; the krw API uses Objective-C blocks so the bridge must
  be ObjC. `terminus_bridge.c` is not in the repo.
  - Includes `terminus/krw/krw.h`, Foundation, `<mach-o/loader.h>`.
  - Tunables at top: `TERMINUS_SUPPORTED_MACHINE_PREFIX "iPhone18,"`,
    `TERMINUS_OS_MAJOR 27`, `_MIN_MINOR 0`, `_MAX_MINOR 2`.
  - Hook 1 (`terminus_check_support`): device/OS check + offset plausibility
    (allproc looks like canonical kernel VA; pid/ucred offsets 1..0x3fff;
    ofiles 0 allowed). **Does not exploit**; real validation is deferred to
    dry run / start (see §4).
  - Hook 2 (`terminus_dry_run`): panic guard (arm marker in
    `Documents/.terminus_attempts`, 90 s boot cooldown, 45 s retry cooldown,
    refuse after 2 consecutive restarts), `krw_init(logger)` (retry once on
    `KRWStatusSlideStaged`), `krw_info()`, `krw_process_layout()`,
    `krw_kreadbuf(kernelBase, &magic)` and checks `MH_MAGIC_64`, compares
    non-zero manifest offsets with derived layout, always `krw_deinit()`.
    Output text includes `kernel_base`, `slide`, `macho_magic`, `allproc`,
    `pid_off`, `ucred_off`, and placeholders/mismatch notes. Zero placeholders
    are accepted so the device can report real values.
  - Hook 3 (`terminus_start_session`): checks identity + sane offsets, then
    **gates on `TerminusDeliveryAvailable()` which returns `NO`** →
    returns `TERMINUS_ERR_NOT_IMPLEMENTED` **before running the exploit**.
    Code after the gate is the intended flow: krw_init, layout compare,
    `TerminusDeliveryStart()`, session handle 1. It is currently unreachable
    because the delivery functions are stubs.
  - Hook 4 (`terminus_push_coords`): validates session/coords, then calls
    `TerminusDeliveryPush()` stub returning `NOT_IMPLEMENTED`.
  - Hook 5 (`terminus_teardown`): `TerminusDeliveryStop()`, `krw_deinit()`,
    clears state, removes attempt marker; idempotent for an already-torn-down
    handle; `TERMINUS_NO_SESSION` returns `NOT_INITIALIZED`.
- Delivery stubs (`TerminusDeliveryAvailable/Start/Push/Stop`) are grouped
  with a long comment explaining Option A (ucred/entitlement +
  `CLSimulationManager`) vs Option B (RemoteCall into `locationd`).
- Vendored core copied unmodified from `34306/FilzaJailed27` commit
  `6e575867e472a35708bb88698f2e0ddeb53c793d`:
  - `PinDrop/PinDrop/TerminusEngine/terminus/` (`krw`, `kaslr`, `kpf`,
    `third_party/libgrabkernel2`, `third_party/partial`, `resources/*.hwx`,
    licenses).
  - `LICENSE-FilzaJailed27.txt` + `NOTICE.md` (provenance, GPL-3.0 note).
  - Needed because the scaffold core is not included anywhere else.

### Build config / CI / manifest

- `PinDrop/PinDrop/project.yml`
  - sources: `App`, `Shared`, `Spoofing`, `TerminusEngine` (excludes
    `terminus/resources/*.hwx`, `**/*.md`, `**/*.txt`), plus
    `TerminusEngine/terminus/resources` and `Resources` as resource build
    phases (so 7 `.hwx` + `offsets.json` land in the bundle).
  - dependencies: `IDevice.xcframework` (existing), `IOKit.framework`, widget.
  - settings: **`CLANG_ENABLE_OBJC_ARC: YES`** (required — FilzaJailed27 says
    the Terminus ObjC code is written for ARC; scaffold's `-fno-objc-arc`
    instruction is wrong for this core), `OTHER_LDFLAGS: "-lc++ -lz
    -lcompression -lsandbox"`, `SWIFT_OBJC_BRIDGING_HEADER:
    App/PinDrop-Bridging-Header.h`, `HEADER_SEARCH_PATHS` for `$(SRCROOT)`,
    TerminusEngine and core include dirs, `GCC_PREPROCESSOR_DEFINITIONS:
    grab_kernelcache=terminus_grab_kernelcache`. IOSurface not linked
    (core dlopens private frameworks; no IOSurface symbols referenced).
- `offsets.json` at repo root and identical copy at
  `PinDrop/PinDrop/Resources/offsets.json`: iPhone 17 (`iPhone18,3`), iOS
  `"27.2"`, empty `verified_builds`, all four offsets `0x0`, updated notes.
- `.github/workflows/build.yml` — now triggers on `main` + manual; no longer
  unzips the old zip; builds from `PinDrop/` with Rust + XcodeGen, same
  unsigned build.
- `.github/workflows/terminus.yml` — new; triggers on push to
  `feat/terminus-backend` + manual; same Rust/XcodeGen build; uploads
  `PinDrop-terminus-unsigned.ipa`.
- `codemagic.yaml` — `ipa` workflow updated (no unzip); new
  `terminus-experimental` workflow on `feat/terminus-backend`, unsigned build
  like existing.
- Root `README.md` — Terminus section + link to `PinDrop/PinDrop/HOW-TO.md`.

## 4. Important deviations from the scaffold/plan (intentional)

1. **File name:** bridge is `.m`, not `.c` (krw API uses blocks/ObjC).
2. **ARC:** target uses ARC (`CLANG_ENABLE_OBJC_ARC: YES`) instead of
   per-file `-fno-objc-arc`. Do not switch the vendored core to
   `-fno-objc-arc`.
3. **Hook 1 cannot use krw reads:** pre-flight runs at launch and must never
   exploit. It only checks sysctls + offset plausibility. Real offset
   validation happens inside the dry run / session start against
   `krw_process_layout()` (allproc, pid, ucred) *before* any kernel write.
4. **Offset semantics:** `allproc_off` = unslid kernel VA of `allproc`;
   `pid_off` = `proc.p_pid`; `ucred_off` = `proc_ro.p_ucred`;
   `ofiles_off` = reserved, **not derived/validated**, may stay `0x0`.
   The dry-run result line prints values formatted for copying into
   `offsets.json`.
5. **Hooks 3/4 (location delivery) are NOT implemented.** The FilzaJailed27
   core has kernel R/W, KASLR, KPF (patchfinder), sandbox tokens, but no CoreLocation
   delivery. `terminus_delivery_available()` returns false, so
   `terminus_check_support()` and `terminus_start_session()` fail fast with
   `TERMINUS_ERR_NOT_IMPLEMENTED` before exploiting. This is deliberate
   safety. See the 2026-12-29 update above: the Cyanide driver is compiled in
   but its Duo session is a stub. `krw_sandbox_issue_tokens` exists in the
   core but is not needed for location spoofing.
6. **Manifest gate:** exact build pin wins, else major.minor; `manifest_version
   == 1` required. Remote URL points at `main`; before merging, the app uses
   the bundled copy (remote 404 → fallback).
7. **Safety rails from upstream added:** boot/retry cooldowns, panic marker,
   no auto-retry of tunnel-free failures in `Spoofer`.
8. **Provider `dryRun()` is async** (not sync as scaffold): it runs on the
   engine queue so the UI is not blocked during the exploit.

## 5. What has been verified and what has NOT

Verified on this Windows PC:
- JSON files parse; both `offsets.json` copies match; referenced files exist;
  brace counting on Swift/bridge files. (PyYAML not installed; YAML was only
  read by eye.)
- `terminus_bridge.m` **syntax-checked clean with host clang 23** using
  hand-made stub headers in `/tmp` (deleted afterwards):
  `clang -fsyntax-only -fobjc-runtime=gnustep-2.0 -fobjc-arc -fblocks
  -Wall -Wextra -Wpedantic -Wshadow -Wstrict-prototypes ...` → rc 0, no
  warnings (after `-Wno-gnu-conditional-omitted-operand`, since `?:` is used
  and supported by Apple clang). Also compiled to a synthetic `.o` and the
  header alone passed C and C++ includes. **Caveat:** this only checks syntax
  against stubs, not the real iOS SDK/Foundation.
- Vendored core files were **not** fully syntax-checked: host stubs were too
  thin (missing `UIKit`, `zlib`, `compression`, `NSURLSession`, etc.) and the
  attempt was abandoned. They compile unchanged upstream in FilzaJailed27
  with Xcode/theos, but the first real check is CI.

NOT verified: Swift compile/typecheck, XcodeGen generation, full C/ObjC link
with iOS SDK, any runtime behaviour, CI workflow runs, device dry run.
The earlier assistant attempt to "compile the bridge locally" got stuck in
many no-op terminal calls; do not repeat that loop. If you need to redo it,
the full working command pattern is:
`clang -fsyntax-only -fobjc-runtime=gnustep-2.0 -fobjc-arc -fblocks -Wall
-Wextra -Wpedantic -Wshadow -Wstrict-prototypes
-Wno-gnu-conditional-omitted-operand -Wno-unused-parameter
-Wno-unused-function -std=gnu17 -nostdinc -isystem
"C:/Program Files/LLVM/lib/clang/23/include" -I<stubs> -I<PinDrop> -I<TerminusEngine>
-I<TerminusEngine/terminus/krw> <bridge.m>`
(the stubs need: Foundation with NS_ENUM/NS_OPTIONS/NS_ASSUME_NONNULL macros,
NSString integerValue/UTF8String, NSArray firstObject, NSFileManager
URLsForDirectory/attributesOfItemAtPath, NSDictionary fileModificationDate,
NSMutableString string/appendFormat/appendString, dispatch_once, mach-o
MH_MAGIC_64, sysctl prototypes, `nil` as `((void*)0)`, plus simple
`math.h`/`stdio.h`/`string.h`/`unistd.h`).

## 6. Next steps (in order)

1. **Commit + push** the working tree on `feat/terminus-backend` (the user
   must do this, or explicitly ask you to):
   `cd PinDrop && git add -A && git commit -m "Add Terminus backend scaffold"
   && git push -u origin feat/terminus-backend`.
2. **Watch GitHub Actions `PinDrop Terminus CI`.** If it fails, fix compile
   errors in order: XcodeGen spec → Swift type errors (likely spots:
   `TerminusKernelOffsets.cStruct`, C struct field labels, async/actor
   warnings, `onQueue` closures) → ObjC/C core flags/headers → link flags.
3. **Install artifact** with SideStore on the iPhone 17 (iPhone18,3, iOS
   27.2.x).
4. **Run Settings › Engine › Terminus dry run once.** It downloads the exact
   kernelcache via libgrabkernel2 (needs network), resolves KASLR, runs the
   patchfinder, reads the Mach-O header, prints derived offsets, tears down.
   If it fails read the result line / Console `[Terminus]` logs. Do not spam
   it; the panic guard and upstream krw state can require a reboot + 90 s
   wait. Note: upstream FilzaJailed27's static profiles do not include
   iPhone18,3; it will rely on patchfinder-derived profile
   (`KRWTargetProfileFromPatchfinder`), which must succeed for the dry run.
5. **Fill `offsets.json`** (both copies) with `allproc`, `pid_off`,
   `ucred_off`; keep `ofiles_off` `0x0`; optionally pin exact build in
   `verified_builds`. Commit/push. After merge to `main` the remote URL works;
   before merge the bundled copy is used.
6. **Implement hooks 3/4 (the real remaining work):** port a location delivery
   backend into `TerminusDeliveryAvailable/Start/Push/Stop` in
   `terminus_bridge.m`. Reference: `kolbicz/Cyanide-terminus` (GPL-3.0) has
   `Cyanide/TaskRop/RemoteCall.*` + `Cyanide/tweaks/location_sim.m` driving
   `CLSimulationManager` in a host process (Maps/locationd); that is a large
   separate port (~8k lines) and needs kernel R/W to get task ports etc.
   Alternative Option A (patch own ucred/entitlement and run
   `CLSimulationManager` in-process) is not implemented anywhere we have.
   Once real delivery exists: return `YES` from `TerminusDeliveryAvailable()`,
   fill `TerminusDeliveryStart/Push/Stop`, update the header comment/README,
   and make sure `terminus_dry_run` still works. Keep `krw_init` held open for
   the session lifetime and `krw_deinit` in teardown.
7. **Test matrix (plan Phases 2→5):** Wi-Fi / 5G / Airplane Mode transitions
   with LocalDevVPN off; check Maps, Find My, WhatsApp stay pinned.
8. **Housekeeping:** consider wiring `SpoofCoordinator.appWillTerminate()` to
   app termination; update `PinDrop/HOW-TO.md` when Tunnel-Free actually
   works; check GPL-3.0 obligations for the bundled Terminus core and
   SideInstaller's non-commercial license.

## 7. Gotchas / quick reference

- Do not edit the zips; CI builds from `PinDrop/PinDrop/`.
- `TerminusEngine/terminus/resources/*.hwx` must remain bundle resources
  (krw loads `read_template.hwx`, etc. from `NSBundle`); do not exclude them
  from resources.
- `grab_kernelcache=terminus_grab_kernelcache` preprocessor define is needed
  to avoid clashing with libgrabkernel naming; it is already in
  `project.yml`.
- Header search paths for core: `TerminusEngine`, `.../terminus/krw`,
  `.../kaslr`, `.../kpf`, `.../third_party/libgrabkernel2/include`,
  `.../third_party/partial/include`; all already in `project.yml`.
- Link libs: `-lc++ -lz -lcompression -lsandbox`, `IOKit.framework`.
  `IOSurface.framework` was removed (core dlopens private frameworks).
- `TerminusSpoofProvider.start` refuses when `cachedAvailable == false`; after
  filling offsets, pre-flight passes only when `terminus_check_support`
  returns OK (machine prefix `iPhone18,`, iOS 27.0–27.2, plausible offsets).
- `offsets.json` with `0x0` → pre-flight BAD_OFFSETS → toggle disabled but
  **dry run still allowed** (provider keeps `entry` even when gate fails).
- `Spoofer` timer: Tunnel-Free first success sets `engineStarted = true`;
  stop resets it. DVT retry behaviour preserved.
- All engine calls are serialised on provider queues; never call the C bridge
  from the main thread for `dry_run`/`start_session`.

## 8. Key paths

- App: `PinDrop/PinDrop/App/` (`Spoofer.swift`, `Screens.swift`,
  `PinDropApp.swift`, `PinDrop-Bridging-Header.h`)
- Spoofing: `PinDrop/PinDrop/Spoofing/` (5 files)
- Bridge/core: `PinDrop/PinDrop/TerminusEngine/` (`terminus_bridge.h/.m`,
  `terminus/`, `NOTICE.md`, `LICENSE-FilzaJailed27.txt`)
- Manifest: `offsets.json` and `PinDrop/PinDrop/Resources/offsets.json`
- Build: `PinDrop/PinDrop/project.yml`
- CI: `codemagic.yaml`, `.github/workflows/build.yml`,
  `.github/workflows/terminus.yml`
- User guide: `PinDrop/PinDrop/HOW-TO.md`
