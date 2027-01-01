import Foundation

/// Generates a standard Apple `com.apple.dnsSettings.managed` configuration profile
/// (`.mobileconfig`) that works on stock iOS without requiring private entitlements.
enum LocationShieldProfile {
    static let domains = ["gs-loc.apple.com", "gs-loc-cn.apple.com"]

    static func xmlString(
        profileUUID: String = "3F2E9B14-7A5C-4D88-B103-9E4A2C6F5100",
        payloadUUID: String = "6A91D4C2-8B3E-4F1A-9D22-5C7E0F12A801"
    ) -> String {
        let domainEntries = domains.map { "\t\t\t\t\t<string>\($0)</string>" }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>PayloadContent</key>
        \t<array>
        \t\t<dict>
        \t\t\t<key>DNSSettings</key>
        \t\t\t<dict>
        \t\t\t\t<key>AllowFailover</key>
        \t\t\t\t<false/>
        \t\t\t\t<key>DNSProtocol</key>
        \t\t\t\t<string>HTTPS</string>
        \t\t\t\t<key>ServerAddresses</key>
        \t\t\t\t<array>
        \t\t\t\t\t<string>127.0.0.1</string>
        \t\t\t\t</array>
        \t\t\t\t<key>ServerURL</key>
        \t\t\t\t<string>https://127.0.0.1/dns-query</string>
        \t\t\t\t<key>SupplementalMatchDomains</key>
        \t\t\t\t<array>
        \(domainEntries)
        \t\t\t\t</array>
        \t\t\t</dict>
        \t\t\t<key>PayloadDescription</key>
        \t\t\t<string>Routes Apple Wi-Fi location lookup domains to a non-resolving loopback DoH endpoint to help prevent location snap-back during DVT simulation.</string>
        \t\t\t<key>PayloadDisplayName</key>
        \t\t\t<string>PinDrop Location Shield DNS</string>
        \t\t\t<key>PayloadIdentifier</key>
        \t\t\t<string>com.pindrop.locationshield.dns</string>
        \t\t\t<key>PayloadType</key>
        \t\t\t<string>com.apple.dnsSettings.managed</string>
        \t\t\t<key>PayloadUUID</key>
        \t\t\t<string>\(payloadUUID)</string>
        \t\t\t<key>PayloadVersion</key>
        \t\t\t<integer>1</integer>
        \t\t\t<key>ProhibitDisablement</key>
        \t\t\t<false/>
        \t\t</dict>
        \t</array>
        \t<key>PayloadDescription</key>
        \t<string>Optional DNS configuration profile for PinDrop DVT location simulation. Only affects gs-loc.apple.com and gs-loc-cn.apple.com.</string>
        \t<key>PayloadDisplayName</key>
        \t<string>PinDrop Location Shield</string>
        \t<key>PayloadIdentifier</key>
        \t<string>com.pindrop.locationshield.profile</string>
        \t<key>PayloadRemovalDisallowed</key>
        \t<false/>
        \t<key>PayloadType</key>
        \t<string>Configuration</string>
        \t<key>PayloadUUID</key>
        \t<string>\(profileUUID)</string>
        \t<key>PayloadVersion</key>
        \t<integer>1</integer>
        </dict>
        </plist>
        """
    }

    static func exportURL() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PinDrop-Location-Shield.mobileconfig")
        guard let data = xmlString().data(using: .utf8) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
