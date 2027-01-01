import Foundation
import IDevice
import UIKit
import UserNotifications

/// Clean-room on-device RemotePairing host using upstream jkcoxson/idevice (MIT).
/// Calls `pairable_host_accept`, `pairable_host_cancel_*`, and `rp_pairing_file_write` directly.
@MainActor
final class OnDevicePairing: ObservableObject {
    @Published var running = false
    @Published var status = ""
    @Published var pinCode: String?

    private var cancelToken: OpaquePointer?
    private let worker = DispatchQueue(label: "com.pindrop.pairing")

    func start(onSuccess: @escaping () -> Void) {
        guard !running else { return }
        running = true
        pinCode = nil
        status = "Waiting for device pairing… Open Settings › Privacy & Security › Developer Mode or Remote Pairing."

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let token = pairable_host_cancel_new()
        cancelToken = token
        let hostName = UIDevice.current.name
        let model = "iPhone"
        let outputPath = LocationSimulator.pairingURL.path

        let ctx = Unmanaged.passRetained(self).toOpaque()

        worker.async { [token] in
            var pairingHandle: OpaquePointer?
            let err = hostName.withCString { namePtr in
                model.withCString { modelPtr in
                    pairable_host_accept(
                        namePtr,
                        modelPtr,
                        0, // auto-select port
                        { pinPtr, rawCtx in
                            guard let pinPtr, let rawCtx else { return }
                            let pin = String(cString: pinPtr)
                            let owner = Unmanaged<OnDevicePairing>.fromOpaque(rawCtx).takeUnretainedValue()
                            Task { @MainActor in
                                owner.pinCode = pin
                                owner.status = "Enter pairing PIN: \(pin)"
                                owner.sendPinNotification(pin)
                            }
                        },
                        ctx,
                        token,
                        nil,
                        nil,
                        &pairingHandle
                    )
                }
            }

            if let token { pairable_host_cancel_free(token) }

            let result: Result<Void, Error>
            if let err {
                let text = err.pointee.message.map { String(cString: $0) } ?? "Pairing error \(err.pointee.code)"
                idevice_error_free(err)
                result = .failure(SimError(errorDescription: text))
            } else if let pairingHandle {
                defer { rp_pairing_file_free(pairingHandle) }
                let writeErr = outputPath.withCString { pathPtr in
                    rp_pairing_file_write(pairingHandle, pathPtr)
                }
                if let writeErr {
                    let text = writeErr.pointee.message.map { String(cString: $0) } ?? "Write error \(writeErr.pointee.code)"
                    idevice_error_free(writeErr)
                    result = .failure(SimError(errorDescription: text))
                } else {
                    result = .success(())
                }
            } else {
                result = .failure(SimError(errorDescription: "Pairing completed without a pairing file."))
            }

            Task { @MainActor in
                let owner = Unmanaged<OnDevicePairing>.fromOpaque(ctx).takeRetainedValue()
                owner.cancelToken = nil
                owner.running = false
                owner.pinCode = nil
                switch result {
                case .success:
                    owner.status = "Paired successfully!"
                    onSuccess()
                case .failure(let error):
                    owner.status = "Pairing failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func cancel() {
        if let cancelToken {
            pairable_host_cancel_signal(cancelToken)
        }
        status = "Cancelling pairing…"
    }

    private func sendPinNotification(_ pin: String) {
        let content = UNMutableNotificationContent()
        content.title = "PinDrop Pairing PIN"
        content.body = "Enter \(pin) to pair this iPhone."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(
                identifier: "pindrop-pairing-pin",
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.2, repeats: false)
            )
        )
    }
}
