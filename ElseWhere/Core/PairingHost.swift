import Foundation
import UIKit
import UserNotifications

/// Creates a remote pairing file on the phone itself, without a computer.
///
/// Since iOS 27 an iPhone can start pairing *to* a host: Settings lists hosts
/// that advertise `_remotepairing-pairable-host._tcp`, the user picks one, the
/// phone connects and asks for the host's six-digit code. ElseWhere plays that
/// host: it publishes the service through the system Bonjour, accepts the
/// phone's connection and lets idevice run the pairing on that socket. The
/// result is the same kind of file LL Pair exports.
@MainActor
final class PairingHost: NSObject, ObservableObject, NetServiceDelegate {
    enum Phase: Equatable {
        case idle
        case advertising
        case waitingForCode(String)
        case done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var note = ""

    nonisolated static let hostName = "ElseWhere"
    private static let serviceType = "_remotepairing-pairable-host._tcp."

    private var service: NetService?
    private var worker: Worker?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let keeper = BackgroundKeeper()
    var onPaired: ((Data) -> Void)?

    func start() {
        cancel()
        phase = .advertising
        note = L("Готовлю сопряжение…")
        requestNotificationPermission()
        requestLocalNetworkAccess()
        keepAliveInBackground()

        let worker = Worker()
        self.worker = worker
        worker.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        worker.start()
    }

    func cancel() {
        worker?.cancel()
        worker = nil
        service?.stop()
        service = nil
        endKeepAlive()
        if phase != .done { phase = .idle }
    }

    // MARK: - Events from the worker thread

    private func handle(_ event: Worker.Event) {
        switch event {
        case .ready(let serviceID, let port, let txt):
            publish(name: serviceID, port: port, txt: txt)
            note = L("Жду iPhone. Открой Настройки и выбери «%@».", "\(Self.hostName)")
        case .attempt:
            note = L("iPhone подключился, идёт сопряжение…")
        case .pin(let pin):
            phase = .waitingForCode(pin)
            UIPasteboard.general.string = pin
            notify(pin: pin)
        case .attemptFailed(let message):
            note = L("Попытка не удалась: %@. Жду следующую…", "\(message)")
        case .paired(let data):
            service?.stop()
            service = nil
            endKeepAlive()
            phase = .done
            note = L("Сопряжение создано")
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            onPaired?(data)
        case .failed(let message):
            service?.stop()
            service = nil
            endKeepAlive()
            phase = .failed(message)
        }
    }

    private func publish(name: String, port: Int, txt: [String: Data]) {
        let service = NetService(domain: "local.", type: Self.serviceType, name: name, port: Int32(port))
        service.delegate = self
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        self.service = service
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Task { @MainActor in
            self.handle(.failed(L("iOS не дал объявить службу. Разреши ElseWhere доступ к локальной сети: Настройки → Конфиденциальность и безопасность → Локальная сеть")))
        }
    }

    // MARK: - Staying alive while the user is in Settings

    private func keepAliveInBackground() {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "pairing") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
        keeper.start()
    }

    private func endKeepAlive() {
        keeper.stop()
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    // MARK: - Local network permission

    private var probe: NetServiceBrowser?

    /// Publishing alone does not always trigger iOS's local network prompt, and
    /// without that permission the phone never sees the advertised host. A short
    /// browse makes iOS ask right away.
    private func requestLocalNetworkAccess() {
        let browser = NetServiceBrowser()
        browser.searchForServices(ofType: Self.serviceType, inDomain: "local.")
        probe = browser
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.probe?.stop()
            self?.probe = nil
        }
    }

    // MARK: - Code notification

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(pin: String) {
        let content = UNMutableNotificationContent()
        content.title = L("Код сопряжения: %@", "\(pin)")
        content.body = L("Введи его в Настройках. Код уже скопирован.")
        content.sound = .default
        let request = UNNotificationRequest(identifier: "pairing-pin", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// Runs the blocking parts (socket accept, idevice handshake) off the main thread.
private final class Worker: @unchecked Sendable {
    enum Event {
        case ready(serviceID: String, port: Int, txt: [String: Data])
        case attempt
        case pin(String)
        case attemptFailed(String)
        case paired(Data)
        case failed(String)
    }

    var onEvent: ((Event) -> Void)?
    private let lock = NSLock()
    private var cancelled = false
    private var listenFD: Int32 = -1

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "ElseWhere.pairing"
        thread.start()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let fd = listenFD
        listenFD = -1
        lock.unlock()
        // Closing the listening socket wakes the blocked accept().
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd) }
    }

    private func run() {
        var handle: OpaquePointer?
        var serviceID: UnsafeMutablePointer<CChar>?
        var txtBytes: UnsafeMutablePointer<UInt8>?
        var txtLength: UInt = 0
        var hostIRK = [UInt8](repeating: 0, count: 16)

        let err = pairable_host_prepare(PairingHost.hostName, nil, false, &handle, &serviceID,
                                        &txtBytes, &txtLength, &hostIRK)
        if let err {
            onEvent?(.failed(message(err)))
            return
        }
        defer { pairable_host_free(handle) }

        let name = serviceID.map { String(cString: $0) } ?? PairingHost.hostName
        if let serviceID { idevice_string_free(serviceID) }
        var txt: [String: Data] = [:]
        if let txtBytes {
            let data = Data(bytes: txtBytes, count: Int(txtLength))
            idevice_data_free(txtBytes, txtLength)
            txt = Self.txtRecords(from: data)
        }

        guard let (fd, port) = Self.listen() else {
            onEvent?(.failed(L("не удалось открыть порт для сопряжения")))
            return
        }
        lock.lock(); listenFD = fd; lock.unlock()
        defer { cancel() }

        onEvent?(.ready(serviceID: name, port: port, txt: txt))

        // The phone may connect more than once (e.g. a probe before the user
        // picks the host), so keep accepting until one pairing succeeds.
        while !isCancelled {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if !isCancelled { onEvent?(.failed(L("соединение прервано"))) }
                return
            }
            onEvent?(.attempt)

            let box = Unmanaged.passRetained(PinBox { [weak self] pin in self?.onEvent?(.pin(pin)) })
            var pairing: OpaquePointer?
            let acceptErr = pairable_host_accept_fd(handle, client, { pin, context in
                guard let pin, let context else { return }
                Unmanaged<PinBox>.fromOpaque(context).takeUnretainedValue().handler(String(cString: pin))
            }, box.toOpaque(), nil, &pairing)
            box.release()
            close(client)

            if let acceptErr {
                onEvent?(.attemptFailed(message(acceptErr)))
                continue
            }
            if let pairing, let data = Self.serialize(pairing, hostIRK: hostIRK) {
                onEvent?(.paired(data))
            } else {
                onEvent?(.failed(L("не удалось сохранить pairing file")))
            }
            if let pairing { rp_pairing_file_free(pairing) }
            return
        }
    }

    private final class PinBox {
        let handler: (String) -> Void
        init(_ handler: @escaping (String) -> Void) { self.handler = handler }
    }

    private func message(_ err: UnsafeMutablePointer<IdeviceFfiError>) -> String {
        let text = err.pointee.message.map { String(cString: $0) } ?? L("неизвестная ошибка")
        idevice_error_free(err)
        return text
    }

    /// Dual-stack TCP listener on a free port.
    private static func listen() -> (Int32, Int)? {
        let fd = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return nil }
        var off: Int32 = 0, on: Int32 = 1
        setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_addr = in6addr_any
        addr.sin6_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 4) == 0 else { close(fd); return nil }

        var actual = sockaddr_in6()
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return (fd, Int(UInt16(bigEndian: actual.sin6_port)))
    }

    private static func txtRecords(from plistData: Data) -> [String: Data] {
        guard let dict = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any] else {
            return [:]
        }
        var records: [String: Data] = [:]
        for (key, value) in dict {
            switch value {
            case let data as Data: records[key] = data
            case let string as String: records[key] = Data(string.utf8)
            case let number as NSNumber: records[key] = Data(number.stringValue.utf8)
            default: break
            }
        }
        return records
    }

    /// Pairing file bytes, with this host's altIRK kept alongside so the phone
    /// can still recognize the host if it is ever advertised again.
    private static func serialize(_ pairing: OpaquePointer, hostIRK: [UInt8]) -> Data? {
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        guard rp_pairing_file_to_bytes(pairing, &bytes, &length) == nil, let bytes else { return nil }
        let data = Data(bytes: bytes, count: Int(length))
        idevice_data_free(bytes, length)
        guard var dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return data
        }
        dict["host_alt_irk"] = Data(hostIRK)
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? data
    }
}
