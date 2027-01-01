# PinDrop — Complete Project Handoff

Date: 2027-01-01

## 1. Project Overview
**PinDrop** is a clean-room, MIT-licensed iOS location simulation app built with **SwiftUI** and upstream [`jkcoxson/idevice`](https://github.com/jkcoxson/idevice) (`v0.1.69`, MIT License).
- **GitHub Repository:** `https://github.com/Landon0401/PinDrop` (`main` branch)
- **Discord Community:** `https://discord.gg/jzpH9fndY`
- **Local Windows Path:** `C:\Users\yash\.gemini\antigravity\scratch\PinDrop-MIT`
- **macOS VM Build Path:** `~/PinDrop-MIT` (on `macos-tahoe` via `reims-go`, SSH `yashpawar@127.0.0.1:2222`, key `C:\Users\yash\.ssh\pindrop_vm_ed25519`)

## 2. Architecture & Key Files
- `rust/Cargo.toml` & `rust/src/lib.rs`: Builds `libpindrop_core_ffi.a` directly from upstream `jkcoxson/idevice` (`idevice-ffi` with `aws-lc`, `remote_pairing`, `tunnel_tcp_stack`, `rsd`, `dvt`, `location_simulation`, `xpc`, `tcp`, `core_device_proxy`, `pair`, `heartbeat`).
- `App/LocationSimulator.swift`: Serial-queue `IDeviceSession` + `LocationSimulator` (`ObservableObject`) handling DVT `location_simulation_set` / `clear`, live teleport (`moveTo`), free-roam joystick vector math, session telemetry (`ticksSent`, `ticksFailed`, `reconnectCount`, `uptimeText`), `AudioKeepAlive`, and `Use External VPN` mode.
- `App/OnDevicePairing.swift`: Native iOS `NetService` Bonjour advertiser (`_remotepairing-pairable-host._tcp.`) + POSIX `accept()` + `pairable_host_prepare` / `pairable_host_accept_fd` + `rp_pairing_file_write`.
- `App/VPNManager.swift` & `TunnelProv/PacketTunnelProvider.swift`: Optional built-in `NEPacketTunnelProvider` (`10.7.0.2/30` ↔ `10.7.0.1/32`, MTU `1500`) for paid Apple Developer certs. Defaults to `useExternalVPN = true` (LocalDevVPN / StosVPN) so free certs show zero VPN errors.
- `App/Route.swift`: `RouteEngine` with `MKDirections` road snapping, `TravelPreset` (`Walk`, `Bike`, `City`, `Highway`), stop-and-go traffic, dwell time, `Loop`, `Back and forth`, natural GPS drift, and GPX track loading.
- `App/GPXTools.swift`: Zero-dependency GPX 1.1 parser/exporter and coordinate/Google Maps/Apple Maps link parser.
- `App/LocationShieldProfile.swift`: Generates `PinDrop-Location-Shield.mobileconfig` (`com.apple.dnsSettings.managed` for `gs-loc.apple.com` and `gs-loc-cn.apple.com`).
- `App/ProManager.swift` & `App/SupporterSheet.swift`: Keychain-backed supporter unlock system with UPI (`9892587837@fam`), USDC on Base (`0xF00B1564D88AA0cdcBcf7CAfFdf57f2ff260Fbe3`), Discord claim link (`https://discord.gg/jzpH9fndY`), and live Cloudflare Worker verification.
- `App/PinDropApp.swift`: Root `TabView`, `ToastCenter`, and 4-step animated `OnboardingFlow`.
- `App/MapScreen.swift`: Glassmorphic Map HUD, search bar + clipboard paste, floating utility rail, animated pulsing puck, and draggable radial `VirtualJoystickView`.
- `App/Screens.swift`: `LibraryView`, `ConnectView`, and `SettingsView`.
- `docs/index.html`: Static landing website (ready for GitHub Pages).

## 3. Cloudflare Supporter Backend
- **Account:** `Kenlandon8@gmail.com's Account` (`60091c0c688bcc476a28251f330ad117`)
- **KV Namespace:** `pindrop-supporter-keys` (`d6cc739521714b718994b2f7f8a0b55f`)
- **Worker:** `pindrop-supporter-verify`
- **Live Endpoint:** `https://pindrop-supporter-verify.kenlandon8-600.workers.dev/verify`
- **Owner Key (in KV):** `PD-BPVP-JJFA-VN25`
- **Adding new keys:** In Cloudflare Dashboard › KV › `pindrop-supporter-keys`, add key `PD-XXXX-XXXX-XXXX` with value `{"active":true,"note":"donor ref"}`.

## 4. Building & Releasing
```bash
cd rust && IPHONEOS_DEPLOYMENT_TARGET=17.4 cargo build --release --target aarch64-apple-ios && cd ..
HDR=$(find "$HOME/.cargo/git/checkouts" -name "idevice.h" | head -n 1)
mkdir -p rust/include && cp "$HDR" rust/include/idevice.h
printf 'module IDevice {\n    header "idevice.h"\n    export *\n}\n' > rust/include/module.modulemap
xcodebuild -create-xcframework -library rust/target/aarch64-apple-ios/release/libpindrop_core_ffi.a -headers rust/include -output IDevice.xcframework
xcodegen
xcodebuild -project PinDrop.xcodeproj -scheme PinDrop -configuration Release -sdk iphoneos -derivedDataPath dd CODE_SIGNING_ALLOWED=NO build
```
GitHub Actions (`.github/workflows/build.yml`) also builds `PinDrop.ipa` automatically on every push to `main`.
