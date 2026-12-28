import SwiftUI

/// Look: a pocket field map. Ink, map paper and one signal-coral pin with radar rings.
enum Theme {
    static let colors: [Color] = [rgb(0xF0524F), rgb(0x5B5BD6), rgb(0x0C9E8E), rgb(0xE8890C), rgb(0xD6458B)]
    static let paper = dynamic(0xEDF2F4, 0x0D1626)
    static let card = dynamic(0xFFFFFF, 0x18243A)
    static let ink = dynamic(0x14213D, 0xEAF0F6)
    static func rgb(_ v: Int) -> Color { Color(uiColor: ui(v)) }
    private static func ui(_ v: Int) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
}

struct PinBadge: View {
    var icon = "mappin"
    var body: some View {
        ZStack {
            ForEach(1..<4) { i in
                Circle().stroke(TintShapeStyle().opacity(0.4 / Double(i)), lineWidth: 2).frame(width: 64 + CGFloat(i) * 34)
            }
            Circle().fill(.tint).frame(width: 76)
            Image(systemName: icon).font(.system(size: 32, weight: .bold)).foregroundStyle(.white)
        }
        .frame(height: 170).accessibilityHidden(true)
    }
}

/// Chunky button with a solid lower edge that presses in.
struct PinButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let down: CGFloat = configuration.isPressed ? 3 : 0
        configuration.label.font(.headline).foregroundStyle(.white)
            .padding(.vertical, 14).frame(maxWidth: .infinity)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(.tint)
                    RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.25))
                }.offset(y: 4)
                RoundedRectangle(cornerRadius: 16).fill(.tint).offset(y: down)
            }
            .offset(y: down / 2).opacity(enabled ? 1 : 0.45)
    }
}

extension View {
    func paperList() -> some View { scrollContentBackground(.hidden).background(Theme.paper) }
}

struct Trouble: Equatable {
    let title: String, fix: String

    /// Turns a raw status or pairing message into something a person can act on.
    static func from(_ text: String) -> Trouble? {
        let t = text.lowercased()
        guard ["disconnected", "test failed", "stop not confirmed", "pairing failed", "wrong code", "import failed"]
            .contains(where: { t.hasPrefix($0) }) else { return nil }
        func has(_ words: String...) -> Bool { words.contains(where: { t.contains($0) }) }
        if has("wrong code") { return Trouble(title: "Wrong pairing code", fix: "Start pairing again and type the new code.") }
        if has("import failed") { return Trouble(title: "Couldn’t import that file", fix: "Pick the pairing file made for this iPhone.") }
        if has("developermode", "developer mode") { return Trouble(title: "Developer Mode is off", fix: "Settings › Privacy & Security › Developer Mode, then restart.") }
        if has("locked", "password") { return Trouble(title: "iPhone is locked", fix: "Unlock it and try again.") }
        if has("pairing failed") { return Trouble(title: "Pairing didn’t finish", fix: "Keep Developer Mode open, allow Local Network for PinDrop, then retry.") }
        if has("servicenotfound", "service not found", "image") { return Trouble(title: "Location service isn’t ready", fix: "Open SideInstaller’s Location page once, then retry.") }
        if has("pair-verify", "pairing", "hostid", "handshake") { return Trouble(title: "Pairing was rejected", fix: "Create or import a new pairing file in Connect.") }
        if has("refused", "unreachable", "timeout", "timed out", "no candidate", "reset", "broken pipe", "not connected") {
            return Trouble(title: "Can’t reach your iPhone", fix: "Check LocalDevVPN is on with Device IP 10.7.0.1. On mobile data, turn Airplane Mode on until it connects, then off.")
        }
        return Trouble(title: "Connection failed", fix: "Reconnect LocalDevVPN, then test again. Share diagnostics from Connect if it repeats.")
    }
}

struct Toast: View {
    let trouble: Trouble
    let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(trouble.title).font(.headline)
                Text(trouble.fix).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel("Dismiss")
        }
        .padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.orange, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6).padding(.horizontal)
    }
}
