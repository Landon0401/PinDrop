import UniformTypeIdentifiers
import SwiftUI

struct Onboarding: View {
    @ObservedObject var spoofer: Spoofer
    @ObservedObject var pairing: Pairing
    let done: () -> Void
    @State private var page = 0
    @State private var importing = false

    private let pages: [(icon: String, title: String, steps: [String])] = [
        ("mappin", "Drop a pin anywhere", ["Set a test location or play a route.", "Setup takes a few minutes. Your data stays on this iPhone."]),
        ("hammer.fill", "Turn on Developer Mode", ["Open Settings › Privacy & Security › Developer Mode.", "Switch it on and restart your iPhone.", "No option there? Sideload an app first, for example with SideStore."]),
        ("network", "Connect the local VPN", ["Install LocalDevVPN from the App Store and tap Connect.", "Check that Device IP is 10.7.0.1.", "Other VPNs will switch it off."]),
        ("link", "Pair this iPhone", ["On iOS 27 or later, tap Pair below, then go to Developer Mode and tap Pair with PinDrop.", "Type in the code from the notification.", "On older iOS, import a pairing file made on your computer."]),
        ("bolt.fill", "Test the connection", ["After each restart, open SideInstaller’s Location page once.", "On mobile data, turn Airplane Mode on before testing and starting, then off."])
    ]

    var body: some View {
        let p = pages[page]
        VStack(spacing: 16) {
            ProgressView(value: Double(page + 1), total: Double(pages.count))
                .accessibilityLabel("Step \(page + 1) of \(pages.count)")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PinBadge(icon: p.icon).frame(maxWidth: .infinity)
                    Text(p.title).font(.largeTitle.weight(.heavy))
                    ForEach(p.steps, id: \.self) { Text($0) }
                    if page == 3 {
                        if #available(iOS 27, *) {
                            Button("Pair this iPhone") { pairing.start() }.buttonStyle(PinButton()).disabled(pairing.running)
                        }
                        Button("Import pairing file") { importing = true }.buttonStyle(.bordered)
                        if pairing.paired { Label("Pairing file ready", systemImage: "checkmark.seal.fill").foregroundStyle(.green) }
                        Text(pairing.message).bold()
                    }
                    if page == 4 {
                        Button("Test connection") { spoofer.check() }.buttonStyle(PinButton()).disabled(!pairing.paired || spoofer.active)
                        Text(spoofer.status).font(.callout)
                        if let t = Trouble.from(spoofer.status) { Text("\(t.title). \(t.fix)").foregroundStyle(.orange) }
                    }
                }
            }
            Button(page < pages.count - 1 ? "Continue" : "Open the map") {
                if page < pages.count - 1 { page += 1 } else { done() }
            }.buttonStyle(PinButton())
            HStack {
                if page > 0 { Button("Back") { page -= 1 } }
                Spacer()
                Button("Skip setup", action: done)
            }
        }
        .padding(24).foregroundStyle(Theme.ink).background(Theme.paper)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data]) { pairing.importFile($0) }
    }
}
