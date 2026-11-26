import Foundation

/// Error raised by an idevice FFI call, tagged with the step that failed.
struct DeviceError: LocalizedError {
    let step: String
    let code: Int32
    let message: String

    var errorDescription: String? { L("%@: %@ (код %@)", "\(step)", "\(message)", "\(code)") }
}

/// The two kinds of pairing files ElseWhere understands.
enum PairingKind {
    /// Classic lockdown pairing record (HostID, DeviceCertificate…), made by a
    /// computer over USB.
    case lockdown
    /// iOS 17+ remote pairing identity (public_key, private_key, identifier),
    /// what on-device pairing apps such as LL Pair produce.
    case remote

    static func detect(_ data: Data) -> PairingKind? {
        if let handle = lockdownHandle(data) {
            idevice_pairing_file_free(handle)
            return .lockdown
        }
        if let handle = remoteHandle(data) {
            rp_pairing_file_free(handle)
            return .remote
        }
        return nil
    }

    static func lockdownHandle(_ data: Data) -> OpaquePointer? {
        var handle: OpaquePointer?
        let err = data.withUnsafeBytes { raw in
            idevice_pairing_file_from_bytes(raw.bindMemory(to: UInt8.self).baseAddress, UInt(raw.count), &handle)
        }
        if let err { idevice_error_free(err); return nil }
        return handle
    }

    static func remoteHandle(_ data: Data) -> OpaquePointer? {
        var handle: OpaquePointer?
        let err = data.withUnsafeBytes { raw in
            rp_pairing_file_from_bytes(raw.bindMemory(to: UInt8.self).baseAddress, UInt(raw.count), &handle)
        }
        if let err { idevice_error_free(err); return nil }
        return handle
    }
}

/// Talks to the phone's own developer services through the idevice library.
///
/// Everything goes to `deviceIP` (10.7.0.1 with LocalDevVPN), which the VPN
/// loops back to this same iPhone. Depending on the pairing file the session
/// reaches the phone's RSD either through lockdownd's CoreDeviceProxy or through
/// a remote-pairing TLS tunnel, then keeps a DVT LocationSimulation channel
/// open. iOS drops the simulated location as soon as that channel closes.
///
/// Not thread safe: `LocationController` calls it from one serial queue.
final class DeviceSession: @unchecked Sendable {
    private static let dvtService = "com.apple.instruments.dtservicehub"
    private static let hostName = "ElseWhere"

    private var pairingData: Data
    private let kind: PairingKind
    private let deviceIP: String

    private var provider: OpaquePointer?
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var remoteServer: OpaquePointer?
    private var locationSim: OpaquePointer?
    private var heartbeat: Heartbeat?
    private var remotePort: (port: UInt16, viaRemoteXPC: Bool)?

    /// Progress messages for the UI.
    var onStatus: ((String) -> Void)?
    /// Called with the remote pairing file when the phone updated it.
    var onPairingUpdated: ((Data) -> Void)?

    var isConnected: Bool { locationSim != nil }

    init(pairingData: Data, deviceIP: String) throws {
        guard let kind = PairingKind.detect(pairingData) else {
            throw DeviceError(step: "Pairing file", code: -1, message: L("неизвестный формат"))
        }
        self.pairingData = pairingData
        self.kind = kind
        self.deviceIP = deviceIP
        idevice_set_global_timeout(10)
    }

    deinit { disconnect() }

    // MARK: - Public

    func connect() throws {
        disconnect()
        try openTunnel()

        if !serviceAvailable(Self.dvtService) {
            status(L("Developer Disk Image не смонтирован, монтирую…"))
            try mountDeveloperDiskImage()
            closeTunnel()
            try openTunnel()
            guard serviceAvailable(Self.dvtService) else {
                throw DeviceError(step: "DDI", code: -1,
                                  message: L("образ смонтирован, но сервис инструментов не появился. Выключи и включи VPN и попробуй ещё раз"))
            }
        }

        status(L("Открываю канал симуляции геопозиции…"))
        var server: OpaquePointer?
        try check("RemoteServer", remote_server_connect_rsd(adapter, handshake, &server))
        remoteServer = server

        var sim: OpaquePointer?
        try check("LocationSimulation", location_simulation_new(remoteServer, &sim))
        locationSim = sim
        status(L("Подключено"))
    }

    func setLocation(latitude: Double, longitude: Double) throws {
        guard let locationSim else {
            throw DeviceError(step: L("Симуляция"), code: -1, message: L("нет подключения"))
        }
        try check(L("Установка точки"), location_simulation_set(locationSim, latitude, longitude))
    }

    func clearLocation() throws {
        guard let locationSim else { return }
        try check(L("Сброс точки"), location_simulation_clear(locationSim))
    }

    func disconnect() {
        if let locationSim { location_simulation_free(locationSim) }
        locationSim = nil
        if let remoteServer { remote_server_free(remoteServer) }
        remoteServer = nil
        closeTunnel()
    }

    // MARK: - Tunnel

    private func openTunnel() throws {
        switch kind {
        case .lockdown: try openLockdownTunnel()
        case .remote: try openRemotePairingTunnel()
        }
    }

    private func closeTunnel() {
        if let handshake { rsd_handshake_free(handshake) }
        handshake = nil
        if let adapter { adapter_free(adapter) }
        adapter = nil
        heartbeat?.stop()
        heartbeat = nil
        if let provider { idevice_provider_free(provider) }
        provider = nil
    }

    /// Classic pairing: lockdownd → CoreDeviceProxy → RSD.
    private func openLockdownTunnel() throws {
        status(L("Подключаюсь к lockdownd на %@…", "\(deviceIP)"))
        var addr = try ipv4(deviceIP, port: UInt16(LOCKDOWN_PORT))
        guard let pairing = PairingKind.lockdownHandle(pairingData) else {
            throw DeviceError(step: "Pairing file", code: -1, message: L("не читается"))
        }
        // The provider takes ownership of the pairing file.
        var newProvider: OpaquePointer?
        let err = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                idevice_tcp_provider_new($0, pairing, Self.hostName, &newProvider)
            }
        }
        try check("TCP provider", err)
        provider = newProvider
        heartbeat = Heartbeat(provider: newProvider!)

        var proxy: OpaquePointer?
        try check(L("CoreDeviceProxy (включён ли LocalDevVPN?)"), core_device_proxy_connect(provider, &proxy))

        var rsdPort: UInt16 = 0
        if let err = core_device_proxy_get_server_rsd_port(proxy, &rsdPort) {
            core_device_proxy_free(proxy)
            try check(L("RSD порт"), err)
        }

        // Creating the adapter consumes the proxy handle.
        var newAdapter: OpaquePointer?
        try check(L("TCP адаптер"), core_device_proxy_create_tcp_adapter(proxy, &newAdapter))
        adapter = newAdapter

        var stream: OpaquePointer?
        try check(L("Подключение к RSD"), adapter_connect(adapter, rsdPort, &stream))

        // The handshake consumes the stream.
        var newHandshake: OpaquePointer?
        try check("RSD handshake", rsd_handshake_new(stream, &newHandshake))
        handshake = newHandshake
    }

    /// Remote pairing: TCP to the phone's remote-pairing service → pair-verify
    /// with the keys from the file → TLS-PSK tunnel → RSD.
    private func openRemotePairingTunnel() throws {
        guard let pairing = PairingKind.remoteHandle(pairingData) else {
            throw DeviceError(step: "Pairing file", code: -1, message: L("не читается"))
        }
        defer { rp_pairing_file_free(pairing) }

        var failures: [String] = []
        for candidate in try remoteCandidates() {
            status(L("Подключаюсь к %@:%@…", "\(candidate.host)", "\(candidate.port)"))
            do {
                try openRemote(host: candidate.host, port: candidate.port,
                               viaRemoteXPC: candidate.viaRemoteXPC, pairing: pairing)
                remotePort = (candidate.port, candidate.viaRemoteXPC)
                persistRemotePairing(pairing)
                return
            } catch {
                failures.append("\(candidate.host):\(candidate.port) — \(error.localizedDescription)")
            }
        }
        remotePort = nil
        throw DeviceError(step: L("Удалённое сопряжение"), code: -1,
                          message: L("не удалось подключиться. Включён ли LocalDevVPN?\n") + failures.joined(separator: "\n"))
    }

    private struct Candidate: Equatable {
        let host: String
        let port: UInt16
        let viaRemoteXPC: Bool
    }

    private func remoteCandidates() throws -> [Candidate] {
        var list: [Candidate] = []
        if let remotePort {
            list.append(Candidate(host: deviceIP, port: remotePort.port, viaRemoteXPC: remotePort.viaRemoteXPC))
        }

        status(L("Ищу службу сопряжения на iPhone…"))
        let found = ServiceLocator.find(types: ["_remotepairing._tcp.", "_remoted._tcp."])
        for service in found {
            let xpc = service.type.hasPrefix("_remoted")
            list.append(Candidate(host: deviceIP, port: UInt16(service.port), viaRemoteXPC: xpc))
        }
        // The usual port when Bonjour finds nothing.
        list.append(Candidate(host: deviceIP, port: 49152, viaRemoteXPC: false))
        // Last resort: this iPhone's own addresses, in case the service is
        // reachable without the VPN loopback.
        for service in found where service.isThisDevice {
            for address in service.addresses where address.contains(".") {
                list.append(Candidate(host: address, port: UInt16(service.port),
                                      viaRemoteXPC: service.type.hasPrefix("_remoted")))
            }
        }

        var unique: [Candidate] = []
        for item in list where !unique.contains(item) { unique.append(item) }
        return unique
    }

    private func openRemote(host: String, port: UInt16, viaRemoteXPC: Bool, pairing: OpaquePointer) throws {
        var addr = try ipv4(host, port: port)
        var newAdapter: OpaquePointer?
        var newHandshake: OpaquePointer?
        let err = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                viaRemoteXPC
                    ? tunnel_create_remotexpc(sa, socklen_t(MemoryLayout<sockaddr_in>.size), Self.hostName,
                                              pairing, nil, nil, &newAdapter, &newHandshake)
                    : tunnel_create_rppairing(sa, socklen_t(MemoryLayout<sockaddr_in>.size), Self.hostName,
                                              pairing, nil, nil, &newAdapter, &newHandshake)
            }
        }
        try check(viaRemoteXPC ? L("Туннель RemoteXPC") : L("Туннель RPPairing"), err)
        adapter = newAdapter
        handshake = newHandshake
    }

    /// The library may refresh the pairing identity during pair-verify; keep
    /// the stored copy in sync so the next launch still works.
    private func persistRemotePairing(_ pairing: OpaquePointer) {
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        guard rp_pairing_file_to_bytes(pairing, &bytes, &length) == nil, let bytes else { return }
        let updated = Data(bytes: bytes, count: Int(length))
        idevice_data_free(bytes, length)
        if PairingKind.detect(updated) == .remote, updated != pairingData {
            pairingData = updated
            onPairingUpdated?(updated)
        }
    }

    private func serviceAvailable(_ name: String) -> Bool {
        var available = false
        let err = name.withCString { rsd_service_available(handshake, $0, &available) }
        if let err { idevice_error_free(err); return false }
        return available
    }

    // MARK: - Developer Disk Image

    private func mountDeveloperDiskImage() throws {
        guard let ddi = Bundle.main.url(forResource: "DDI", withExtension: nil) else {
            throw DeviceError(step: "DDI", code: -1, message: L("образ не вложен в приложение"))
        }

        // Most devices take the personalized image through the image mounter;
        // the cryptex install is the fallback for ones that don't.
        var failures: [String] = []
        do {
            try mountWithImageMounter(ddi: ddi)
            return
        } catch {
            failures.append(error.localizedDescription)
        }
        do {
            status(L("Пробую установить образ через cryptexd…"))
            try installCryptex(ddi: ddi)
            return
        } catch {
            failures.append(error.localizedDescription)
        }
        throw DeviceError(step: "DDI", code: -1, message: failures.joined(separator: "\n"))
    }

    private func mountWithImageMounter(ddi: URL) throws {
        var mounter: OpaquePointer?
        try check("Image mounter", image_mounter_connect_rsd(adapter, handshake, &mounter))
        defer { image_mounter_free(mounter) }

        if try mountedImageCount(mounter) > 0 {
            return
        }

        let manifest = try Data(contentsOf: ddi.appendingPathComponent("BuildManifest.plist"))
        let paths = try personalizedImagePaths(manifest: manifest)
        let image = try Data(contentsOf: ddi.appendingPathComponent(paths.image))
        let trustCache = try Data(contentsOf: ddi.appendingPathComponent(paths.trustCache))
        let chipID = try uniqueChipID()

        status(L("Загружаю образ на iPhone (%@ МБ) и подписываю у Apple…", "\(image.count / 1_048_576)"))
        let err = image.withUnsafeBytes { imageRaw in
            trustCache.withUnsafeBytes { tcRaw in
                manifest.withUnsafeBytes { manifestRaw in
                    image_mounter_mount_personalized_rsd(
                        mounter, adapter, handshake,
                        imageRaw.bindMemory(to: UInt8.self).baseAddress, imageRaw.count,
                        tcRaw.bindMemory(to: UInt8.self).baseAddress, tcRaw.count,
                        manifestRaw.bindMemory(to: UInt8.self).baseAddress, manifestRaw.count,
                        nil, chipID)
                }
            }
        }
        try check(L("Монтирование образа"), err)
    }

    private func installCryptex(ddi: URL) throws {
        var installed: UnsafeMutablePointer<InstalledCryptexC>?
        try check("cryptexd", cryptexd_installed_ddi(adapter, handshake, &installed))
        if installed != nil {
            cryptexd_free_installed_cryptex(installed)
            return
        }

        var assets: OpaquePointer?
        try check(L("Чтение образа"), ddi.path.withCString { cryptex1_assets_load($0, &assets) })
        defer { cryptex1_assets_free(assets) }
        try check(L("Установка образа"), cryptexd_install_ddi(adapter, handshake, assets, nil))
    }

    private func mountedImageCount(_ mounter: OpaquePointer?) throws -> Int {
        var devices: UnsafeMutablePointer<plist_t?>?
        var count = 0
        try check(L("Список образов"), image_mounter_copy_devices(mounter, &devices, &count))
        if let devices { idevice_plist_array_free(devices, UInt(count)) }
        return count
    }

    /// ECID, read from the trusted lockdown service inside the tunnel.
    private func uniqueChipID() throws -> UInt64 {
        var lockdown: OpaquePointer?
        try check("lockdownd", lockdownd_connect_rsd(adapter, handshake, &lockdown))
        defer { lockdownd_client_free(lockdown) }

        var value: plist_t?
        try check("UniqueChipID", lockdownd_get_value(lockdown, "UniqueChipID", nil, &value))
        defer { plist_free(value) }
        var chipID: UInt64 = 0
        plist_get_uint_val(value, &chipID)
        guard chipID != 0 else {
            throw DeviceError(step: "UniqueChipID", code: -1, message: L("устройство не вернуло ECID"))
        }
        return chipID
    }

    private func personalizedImagePaths(manifest: Data) throws -> (image: String, trustCache: String) {
        let plist = try PropertyListSerialization.propertyList(from: manifest, format: nil)
        guard
            let root = plist as? [String: Any],
            let identities = root["BuildIdentities"] as? [[String: Any]],
            let entries = identities
                .compactMap({ $0["Manifest"] as? [String: Any] })
                .first(where: { $0["PersonalizedDMG"] != nil }),
            let image = ((entries["PersonalizedDMG"] as? [String: Any])?["Info"] as? [String: Any])?["Path"] as? String,
            let trustCache = ((entries["LoadableTrustCache"] as? [String: Any])?["Info"] as? [String: Any])?["Path"] as? String
        else {
            throw DeviceError(step: "DDI", code: -1, message: L("в BuildManifest нет PersonalizedDMG"))
        }
        return (image, trustCache)
    }

    // MARK: - Helpers

    private func ipv4(_ host: String, port: UInt16) throws -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else {
            throw DeviceError(step: L("Адрес"), code: -1, message: L("неверный IP %@", "\(host)"))
        }
        return addr
    }

    private func status(_ text: String) { onStatus?(text) }

    private func check(_ step: String, _ err: UnsafeMutablePointer<IdeviceFfiError>?) throws {
        guard let err else { return }
        let message = err.pointee.message.map { String(cString: $0) } ?? L("неизвестная ошибка")
        let code = err.pointee.code
        idevice_error_free(err)
        throw DeviceError(step: step, code: code, message: message)
    }
}

/// Answers lockdownd's heartbeat so the phone keeps treating this network
/// connection as a live host. Runs on its own thread, which owns and frees the
/// handle once `stop()` is called.
private final class Heartbeat: @unchecked Sendable {
    private let lock = NSLock()
    private var running = true

    init?(provider: OpaquePointer) {
        var client: OpaquePointer?
        if let err = heartbeat_connect(provider, &client) {
            idevice_error_free(err)
            return nil
        }
        guard let client else { return nil }
        let thread = Thread { [self] in run(client) }
        thread.name = "ElseWhere.heartbeat"
        thread.start()
    }

    func stop() {
        lock.lock(); running = false; lock.unlock()
    }

    private var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    private func run(_ client: OpaquePointer) {
        var interval: UInt64 = 15
        while isRunning {
            var next: UInt64 = 0
            if let err = heartbeat_get_marco(client, interval, &next) {
                idevice_error_free(err)
                break
            }
            if let err = heartbeat_send_polo(client) {
                idevice_error_free(err)
                break
            }
            interval = next > 0 ? next : 15
        }
        heartbeat_client_free(client)
    }
}
