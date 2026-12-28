import Foundation
import IDevice
import UserNotifications

/// Pairs the iPhone with itself (iOS 27+), the way SideInstaller does.
final class Pairing: NSObject, ObservableObject {
    @Published var message = ""
    @Published var running = false
    @Published var paired = FileManager.default.fileExists(atPath: Spoofer.pairingURL.path)
    private var service: NetService?
    private var stopper: OpaquePointer?

    func cancel() { if let stopper { si_pairing_cancel(stopper) } }
    private let alive = KeepAlive()

    func importFile(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // A pairing file is a property list; anything else would only fail later.
        guard let data = try? Data(contentsOf: url),
              (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any],
              (try? data.write(to: Spoofer.pairingURL, options: .atomic)) != nil else {
            message = "Import failed."
            return
        }
        paired = true
        message = "Imported."
    }

    func start() {
        guard !running else { return }
        running = true
        message = "Waiting. Open Settings › Privacy & Security › Developer Mode and tap Pair with PinDrop at the bottom."
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        alive.start()
        let out = Spoofer.pairingURL.path
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let stop = si_pairing_cancel_new()
        stopper = stop
        Thread.detachNewThread {
            let ready: SIPairReadyCb = { ctx, id, port, keys, vals, count in
                guard let ctx, let id, let keys, let vals else { return }
                var txt: [String: Data] = [:]
                for i in 0..<count {
                    if let k = keys[i], let v = vals[i] { txt[String(cString: k)] = Data(String(cString: v).utf8) }
                }
                let me = Unmanaged<Pairing>.fromOpaque(ctx).takeUnretainedValue()
                let name = String(cString: id)
                DispatchQueue.main.async {
                    me.service = NetService(domain: "local.", type: "_remotepairing-pairable-host._tcp.",
                                            name: name, port: Int32(port))
                    me.service?.setTXTRecord(NetService.data(fromTXTRecord: txt))
                    me.service?.publish()
                }
            }
            let pin: SIPairPinCb = { pin, ctx in
                guard let pin, let ctx else { return }
                let me = Unmanaged<Pairing>.fromOpaque(ctx).takeUnretainedValue()
                let code = String(cString: pin)
                DispatchQueue.main.async { me.show(code) }
            }
            var result = SIPairResult()
            let rc = si_pairing_run_host("0.0.0.0", 0, "PinDrop", "Mac14,2", out, nil, "PinDrop",
                                         ready, pin, ctx, stop, &result)
            let error = result.error.map { String(cString: $0) } ?? ""
            si_pairing_result_free(&result)
            DispatchQueue.main.async {
                self.stopper = nil
                si_pairing_cancel_free(stop)
                self.service?.stop()
                self.alive.stop()
                self.running = false
                self.paired = FileManager.default.fileExists(atPath: out)
                self.message = rc == 0 ? "Paired. You're ready." : rc == 3 ? "Pairing cancelled." : "Pairing failed: \(error)"
            }
        }
    }

    private func show(_ code: String) {
        message = code.isEmpty ? "Wrong code. Tap Pair with PinDrop again." : "Enter this code in Settings: \(code)"
        let content = UNMutableNotificationContent()
        content.title = "PinDrop pairing"
        content.body = message
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pin", content: content, trigger: nil))
    }
}

// Lets the code's banner show even while PinDrop is on screen.
final class Banners: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
