# PinDrop handoff (26 Dec 2026)
Goal: location-only iOS app based on https://github.com/FrizzleM/SideInstaller (non-commercial, credit required). Owner builds from an iPhone with GitHub Actions.

## History
1. v1: SwiftUI app + Rust static lib (vendored idevice). Spoofs through DVT location simulation over an RPPairing tunnel to 10.7.0.1:49152; re-sends to hold it; disconnect notifications.
2. v2: multi-stop routes, road following, speeds, traffic, waits, pause, loop, wobble, saved routes.
3. Built on GitHub Actions (public repo: PinDrop.zip + .github/workflows/build.yml that unzips and builds). v2 passed; installed with SideStore; spoofing confirmed working on the phone.
4. v3 (current, NOT yet compiled): tabs (Map, Saved, Setup, Settings), hints, settings, on-device pairing for iOS 27+ (ported pairing.rs).

## Files
App/: PinDropApp.swift (tabs, map), Screens.swift, Spoofer.swift, Route.swift, Pairing.swift. rust/: lib and vendored crates. project.yml: XcodeGen.

## Limits
- Needs a loopback VPN. On mobile data only LocalDevVPN works (tunnel opened in Airplane Mode).
- Developer disk image must be loaded after each reboot (SideInstaller does it).
- Background running uses silent audio; iOS may still stop it.

## To do
Build v3, test on-device pairing, maybe add disk image mounting. mph only changes the Settings label.

## v0.5 (Stop reliability; not yet built)
- Rust `LocationSimulationClient::clear` and `set` now time out after 5 s if the iPhone does not answer. Before, a stale tunnel made the call wait forever; the stop command then never ran.
- `Device.stop`: reconnects when the session is gone or stale and retries up to 3 times. It returns success only when the iPhone confirmed the stop.
- `Spoofer`: new `stopping` and `stopFailed` states. The map shows "Stopping…", then "Off" on confirmation, or "Stop not confirmed" with a "Retry stop" button. The silent audio runs until the stop is confirmed.
- `NWPathMonitor`: a network-path change drops the open session, so the next tick connects again (1 s later).
- `lastAck` time is kept and shown on the Connect tab and in diagnostics.
- Pause and Resume are unchanged: they only change `route.paused`; the tick keeps sending the same point.

## Updating
Upload the new PinDrop.zip under the same name; Actions rebuilds. Download the artifact, install with SideStore.

## v0.6 (mobile data; not yet built)
Network changes no longer drop the tunnel. Failures reopen only the DVT channel; the tunnel is dropped after 15 s of failures. Stop keeps the tunnel. 8 s timeouts on channel open. Silent audio restarts after interruptions.

## v0.7 (not yet built)
v0.6 works well on mobile data. Adds a Live Activity (Widget/, Shared/, App/LiveActivity.swift). SideStore must keep app extensions.
