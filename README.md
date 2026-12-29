# PinDrop
IOS location spoofing tool!!!!
Based on SideInstaller by FrizzleM: https://github.com/FrizzleM/SideInstaller
Distributed with FrizzleM's permission on condition that PinDrop stays free and open source, with no in-app purchases or monetisation. These conditions also apply to copies and forks that use SideInstaller's code.

## Terminus branch (`feat/terminus-backend`)

Start here: **[PinDrop/HOW-TO.md](PinDrop/HOW-TO.md)** — six plain steps to
build, install, and run the dry run.

The app sources are now checked in under `PinDrop/` (previously they only lived
inside `PinDrop v0.2.zip`). The old zip files are kept for history.

- Standard Mode: existing DVT tunnel engine (unchanged behaviour).
- Tunnel-Free Mode: Terminus kernel engine. Settings › Engine has the
  Tunnel-Free toggle and the **Terminus dry run** debug button.
- Pre-flight gate: `TerminusSpoofProvider.refreshAvailability()` reads
  `hw.machine`, `kern.osproductversion` and `kern.osversion`, matches
  `offsets.json` (remote copy at the repo root, bundled copy as fallback), and
  calls `terminus_check_support()`. The toggle stays disabled until it passes.
- `offsets.json` at the repo root is fetched from `main`, so it goes live after
  merge. The bundled copy is `PinDrop/Resources/offsets.json`.
- Terminus core: vendored from `34306/FilzaJailed27`, see
  `PinDrop/TerminusEngine/NOTICE.md` (GPL-3.0).

Status: the iPhone 17 (iOS 27.2) offsets are filled in from the device dry run.
The dry run works. Tunnel-Free spoofing does not work yet: the Cyanide
location driver needs a Duo SpringBoard RemoteCall session, and
`PinDrop/TerminusEngine/cyanide/TaskRop/duo_milestone.h` is a stub in this
port. `terminus_delivery_available()` therefore returns false, the pre-flight
gate keeps the Tunnel-Free toggle off, and `terminus_start_session()` refuses
before the exploit with "Tunnel-Free location delivery is not available in
this build". To enable it, port the real Duo session from upstream
Cyanide-terminus and set `TERMINUS_DELIVERY_BACKEND_ENABLED` to 1 in
`PinDrop/TerminusEngine/terminus_bridge.m`.
