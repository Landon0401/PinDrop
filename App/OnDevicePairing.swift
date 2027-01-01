import Darwin
import Foundation
import IDevice
import UIKit
import UserNotifications

/// Clean-room on-device RemotePairing host using upstream jkcoxson/idevice (MIT).
/// Uses `pairable_host_prepare` + native iOS `NetService` Bonjour advertisement +
/// POSIX TCP `accept()` + `pairable_host_accept_fd` so iOS sandbox mDNS works reliably.
@MainActor
final class OnDevicePairing: NSObject, ObservableObject, NetServiceDelegate {
    @Published var running = false
    @Published var status = ""
    @Published var pinCode: String?

    private var netService: NetService?
    private var listenFD: Int32 = -1
    private var cancelled = false
    private let worker = DispatchQueue(label: "com.pindrop.pairing")

    func start(onSuccess: @escaping () -> Void) {
        guard !running else { return }
        running = true
        cancelled = false
        pinCode = nil
        status = "Preparing pairing service…"

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let hostName = UIDevice.current.name
        let model = "iPhone"
        let outputPath = LocationSimulator.pairingURL.path

        var hostHandle: OpaquePointer?
        var serviceIDPtr: UnsafeMutablePointer<CChar>?
        var txtPtr: UnsafeMutablePointer<UInt8>?
        var txtLen: UInt = 0

        let prepErr = hostName.withCString { namePtr in
            model.withCString { modelPtr in
                pairable_host_prepare(
                    namePtr,
                    modelPtr,
                    false,
                    &hostHandle,
                    &serviceIDPtr,
                    &txtPtr,
                    &txtLen,
                    nil
                )
            }
        }

        if let prepErr {
            let text = prepErr.pointee.message.map { String(cString: $0) } ?? "Prepare error \(prepErr.pointee.code)"
            idevice_error_free(prepErr)
            running = false
            status = "Pairing failed: \(text)"
            return
        }

        guard let hostHandle, let serviceIDPtr else {
            running = false
            status = "Pairing failed: could not initialize host."
            return
        }

        let serviceID = String(cString: serviceIDPtr)
        idevice_string_free(serviceIDPtr)

        var txtData: Data?
        if let txtPtr, txtLen > 0 {
            txtData = Data(bytes: txtPtr, count: Int(txtLen))
            idevice_data_free(txtPtr, txtLen)
        }

        // Open IPv4/IPv6 dual-stack or IPv4 TCP listening socket on an ephemeral port
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            pairable_host_free(hostHandle)
            running = false
            status = "Pairing failed: could not open socket."
            return
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(fd, 4) == 0 else {
            close(fd)
            pairable_host_free(hostHandle)
            running = false
            status = "Pairing failed: could not bind listening socket."
            return
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &boundLen)
            }
        }
        let port = Int32(UInt16(bigEndian: boundAddr.sin_port))
        self.listenFD = fd

        // Advertise via iOS native NetService Bonjour
        let service = NetService(domain: "local.", type: "_remotepairing-pairable-host._tcp.", name: serviceID, port: port)
        service.delegate = self
        if let txtData {
            service.setTXTRecord(txtData)
        }
        service.publish()
        self.netService = service
        self.status = "Waiting for iOS pairing… Keep PinDrop open or check Settings."

        let ctx = Unmanaged.passRetained(self).toOpaque()

        worker.async {
            var clientAddr = sockaddr_storage()
            var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(fd, sa, &clientLen)
                }
            }

            if clientFD < 0 {
                pairable_host_free(hostHandle)
                Task { @MainActor in
                    let owner = Unmanaged<OnDevicePairing>.fromOpaque(ctx).takeRetainedValue()
                    owner.cleanupSocketAndService()
                    owner.running = false
                    owner.pinCode = nil
                    if !owner.cancelled {
                        owner.status = "Pairing failed: listener closed."
                    }
                }
                return
            }

            var pairingFile: OpaquePointer?
            let err = pairable_host_accept_fd(
                hostHandle,
                clientFD,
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
                nil,
                &pairingFile
            )

            close(clientFD)
            pairable_host_free(hostHandle)

            let result: Result<Void, Error>
            if let err {
                let text = err.pointee.message.map { String(cString: $0) } ?? "Pairing error \(err.pointee.code)"
                idevice_error_free(err)
                result = .failure(SimError(errorDescription: text))
            } else if let pairingFile {
                defer { rp_pairing_file_free(pairingFile) }
                let writeErr = outputPath.withCString { pathPtr in
                    rp_pairing_file_write(pairingFile, pathPtr)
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
                owner.cleanupSocketAndService()
                owner.running = false
                owner.pinCode = nil
                switch result {
                case .success:
                    owner.status = "Paired successfully!"
                    onSuccess()
                case .failure(let error):
                    if !owner.cancelled {
                        owner.status = "Pairing failed: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    func cancel() {
        cancelled = true
        cleanupSocketAndService()
        running = false
        pinCode = nil
        status = "Pairing cancelled."
    }

    private func cleanupSocketAndService() {
        netService?.stop()
        netService = nil
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
    }

    nonisolated func netServiceDidPublish(_ sender: NetService) {
        Task { @MainActor in
            if self.running && self.pinCode == nil {
                self.status = "Bonjour service live. Waiting for iOS pairing…"
            }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Task { @MainActor in
            self.status = "Bonjour publish failed: \(errorDict)"
        }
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
