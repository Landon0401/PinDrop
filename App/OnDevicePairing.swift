import Darwin
import Foundation
import IDevice
import Network
import UIKit
import UserNotifications

/// Clean-room on-device RemotePairing host using upstream jkcoxson/idevice (MIT).
/// Uses `pairable_host_prepare` + `Network.framework` `NWListener` (which properly
/// triggers iOS Local Network permission & Bonjour advertisement) + `socketpair`
/// bridged to `pairable_host_accept_fd`.
@MainActor
final class OnDevicePairing: NSObject, ObservableObject {
    @Published var running = false
    @Published var status = ""
    @Published var pinCode: String?

    private var listener: NWListener?
    private var activeConnection: NWConnection?
    private var hostHandle: OpaquePointer?
    private var cancelled = false
    private let keepAlive = AudioKeepAlive()
    private let worker = DispatchQueue(label: "com.pindrop.pairing")

    func start(onSuccess: @escaping () -> Void) {
        guard !running else { return }
        running = true
        cancelled = false
        pinCode = nil
        keepAlive.start()
        status = "Preparing pairing service…"

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let hostName = UIDevice.current.name
        let outputPath = LocationSimulator.pairingURL.path

        var handle: OpaquePointer?
        var serviceIDPtr: UnsafeMutablePointer<CChar>?
        var txtPtr: UnsafeMutablePointer<UInt8>?
        var txtLen: UInt = 0

        let prepErr = hostName.withCString { namePtr in
            pairable_host_prepare(
                namePtr,
                nil,   // defaults to "Mac17,7"
                true,  // pinless pairing (all-zero setup code)
                &handle,
                &serviceIDPtr,
                &txtPtr,
                &txtLen,
                nil
            )
        }

        if let prepErr {
            let text = prepErr.pointee.message.map { String(cString: $0) } ?? "Prepare error \(prepErr.pointee.code)"
            idevice_error_free(prepErr)
            running = false
            status = "Pairing failed: \(text)"
            return
        }

        guard let handle, let serviceIDPtr else {
            running = false
            status = "Pairing failed: could not initialize host."
            return
        }
        self.hostHandle = handle

        let serviceID = String(cString: serviceIDPtr)
        idevice_string_free(serviceIDPtr)

        var nwTXTRecord = NWTXTRecord()
        var txtCount = 0
        if let txtPtr, txtLen > 0 {
            let txtData = Data(bytes: txtPtr, count: Int(txtLen))
            idevice_data_free(txtPtr, txtLen)
            if let dict = try? PropertyListSerialization.propertyList(from: txtData, format: nil) as? [String: Any] {
                for (k, v) in dict {
                    if let s = v as? String {
                        nwTXTRecord[k] = s
                        txtCount += 1
                    } else if let d = v as? Data, let s = String(data: d, encoding: .utf8) {
                        nwTXTRecord[k] = s
                        txtCount += 1
                    } else if let n = v as? NSNumber {
                        nwTXTRecord[k] = n.stringValue
                        txtCount += 1
                    }
                }
            }
        }

        do {
            let nwListener = try NWListener(using: .tcp)
            nwListener.service = NWListener.Service(
                name: serviceID,
                type: "_remotepairing-pairable-host._tcp",
                txtRecord: nwTXTRecord
            )

            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.running else { return }
                    switch state {
                    case .ready:
                        if self.pinCode == nil {
                            self.status = "Bonjour service live. Waiting for iOS pairing…"
                        }
                    case .failed(let error):
                        self.cleanup()
                        self.running = false
                        if !self.cancelled {
                            self.status = "Listener failed: \(error.localizedDescription)"
                        }
                    case .cancelled:
                        break
                    default:
                        break
                    }
                }
            }

            nwListener.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in
                    guard let self, self.running, self.activeConnection == nil else {
                        conn.cancel()
                        return
                    }
                    self.activeConnection = conn
                    self.status = "Device connected. Starting handshake…"
                    self.handleConnection(conn, outputPath: outputPath, onSuccess: onSuccess)
                }
            }

            self.listener = nwListener
            nwListener.start(queue: worker)
        } catch {
            pairable_host_free(handle)
            self.hostHandle = nil
            running = false
            status = "Pairing failed: \(error.localizedDescription)"
        }
    }

    private func handleConnection(_ conn: NWConnection, outputPath: String, onSuccess: @escaping () -> Void) {
        guard let handle = hostHandle else {
            conn.cancel()
            return
        }

        var sv: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0 else {
            conn.cancel()
            cleanup()
            running = false
            status = "Pairing failed: could not open socketpair."
            return
        }
        let bridgeFD = sv[0]
        let ideviceFD = sv[1]

        conn.start(queue: worker)

        // Pump NWConnection -> bridgeFD
        func pumpFromNetwork() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    data.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            var sent = 0
                            while sent < data.count {
                                let n = Darwin.write(bridgeFD, base.advanced(by: sent), data.count - sent)
                                if n <= 0 { break }
                                sent += n
                            }
                        }
                    }
                }
                if isComplete || error != nil {
                    Darwin.shutdown(bridgeFD, SHUT_WR)
                } else {
                    pumpFromNetwork()
                }
            }
        }

        // Pump bridgeFD -> NWConnection
        let readSource = DispatchSource.makeReadSource(fileDescriptor: bridgeFD, queue: worker)
        readSource.setEventHandler {
            var buf = [UInt8](repeating: 0, count: 65536)
            let n = Darwin.read(bridgeFD, &buf, buf.count)
            if n > 0 {
                let outData = Data(buf.prefix(n))
                conn.send(content: outData, completion: .contentProcessed { _ in })
            } else {
                readSource.cancel()
            }
        }
        readSource.setCancelHandler {
            Darwin.close(bridgeFD)
        }
        readSource.resume()
        pumpFromNetwork()

        let ctx = Unmanaged.passRetained(self).toOpaque()

        DispatchQueue.global(qos: .userInitiated).async {
            var pairingFile: OpaquePointer?
            let err = pairable_host_accept_fd(
                handle,
                ideviceFD,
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

            Darwin.close(ideviceFD)
            readSource.cancel()
            conn.cancel()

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
                owner.cleanup()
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
        cleanup()
        running = false
        pinCode = nil
        status = "Pairing cancelled."
    }

    private func cleanup() {
        keepAlive.stop()
        listener?.cancel()
        listener = nil
        activeConnection?.cancel()
        activeConnection = nil
        if let hostHandle {
            pairable_host_free(hostHandle)
            self.hostHandle = nil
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
