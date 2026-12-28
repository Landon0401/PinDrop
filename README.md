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

Still to do on device: run the dry run on the iPhone 17 (iOS 27.2), paste the
reported `allproc`, `pid_off` and `ucred_off` into both `offsets.json` copies,
and wire the location delivery hooks (3/4/5 in
`PinDrop/TerminusEngine/terminus_bridge.m`) before Tunnel-Free spoofing can
start. Until then the toggle stays off when offsets are placeholders, and
`terminus_start_session()` returns "location delivery backend is not wired
yet".
