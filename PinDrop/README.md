# PinDrop
Location spoofing only. Based on SideInstaller by FrizzleM (https://github.com/FrizzleM/SideInstaller). Non-commercial use; see LICENSE.md.
Untested: not yet compiled.

## Build (no Mac needed)
Upload this folder's contents (including .github) to a new GitHub repo, run the "build" action, download PinDrop.ipa, sign and install it with SideStore.

## Use
1. Developer Mode on. After every reboot, open SideInstaller's Location page once so the developer disk image is mounted.
2. Export a remote pairing file (SideInstaller's Get Pairing File) and import it.
Import it with the Key button.
3. Turn on a loopback VPN serving 10.7.0.1 (LocalDevVPN, or WireGuard with SideStore's EMProxy on Wi-Fi).
4. Tap the map, then Teleport.

## Mobile data
Needs LocalDevVPN. Turn on Airplane Mode, connect the VPN, tap Teleport, wait for "Spoofing", then turn Airplane Mode off. After a drop, repeat. WireGuard is Wi-Fi only.

## Routes
Tap the map or search to add stops, then Drive route. Road changes need Drive route again; speed, traffic and wait changes apply live. Search and road routing need internet.

## 0.4
Redesigned interface, onboarding, library with history, troubleshooting, privacy page, app icon.
Before publishing IPAs to others, get FrizzleM's written permission: the licence allows sharing derived source, not clearly compiled builds.
