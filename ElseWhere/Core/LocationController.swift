import CoreLocation
import Foundation
import UIKit

/// App state: owns the device session, the background keeper and route walking.
@MainActor
final class LocationController: ObservableObject {
    enum Phase: Equatable {
        case idle, working, active, failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = L("Не подключено")
    @Published private(set) var spoofed: CLLocationCoordinate2D?
    @Published private(set) var walkTarget: CLLocationCoordinate2D?
    @Published private(set) var log: [String] = []
    @Published var hasPairing = PairingStore.isPresent

    @Published var deviceIP: String {
        didSet { UserDefaults.standard.set(deviceIP, forKey: "deviceIP"); dropSession() }
    }
    @Published var walkSpeedKmh: Double {
        didSet { UserDefaults.standard.set(walkSpeedKmh, forKey: "walkSpeed") }
    }

    private let queue = DispatchQueue(label: "ElseWhere.device", qos: .userInitiated)
    private var session: DeviceSession?
    private let keeper = BackgroundKeeper()
    private var walkTimer: Timer?
    private var walkPosition: CLLocationCoordinate2D?
    private var refreshTimer: Timer?
    private var inFlight = false

    init() {
        deviceIP = UserDefaults.standard.string(forKey: "deviceIP") ?? "10.7.0.1"
        let speed = UserDefaults.standard.double(forKey: "walkSpeed")
        walkSpeedKmh = speed > 0 ? speed : 5
        if PairingStore.importFromDocuments() { hasPairing = true }
    }

    // MARK: - Pairing

    /// Result of the last import attempt, shown to the user as an alert.
    @Published var importMessage: String?

    func importPairing(from url: URL) {
        importPairing { try PairingStore.importFile(at: url) }
    }

    func importPairing(data: Data) {
        importPairing { try PairingStore.save(data) }
    }

    func importPairing(text: String) {
        importPairing { try PairingStore.save(text: text) }
    }

    func checkDocumentsFolder() {
        if PairingStore.importFromDocuments() {
            hasPairing = true
            dropSession()
            importMessage = L("Pairing file импортирован из папки ElseWhere")
            note(L("Pairing file импортирован из папки ElseWhere"))
        }
    }

    private func importPairing(_ action: () throws -> Void) {
        do {
            try action()
            hasPairing = true
            dropSession()
            importMessage = L("Pairing file импортирован")
            note(L("Pairing file импортирован"))
        } catch {
            importMessage = L("Не получилось: %@", "\(error.localizedDescription)")
            note(L("Ошибка импорта: %@", "\(error.localizedDescription)"))
        }
    }

    func removePairing() {
        stop()
        PairingStore.remove()
        hasPairing = false
    }

    func requestLocationAccess() {
        keeper.requestAuthorization()
    }

    // MARK: - Actions

    func teleport(to coordinate: CLLocationCoordinate2D) {
        stopWalking()
        send(coordinate, reportErrors: true)
    }

    func walk(to target: CLLocationCoordinate2D, from start: CLLocationCoordinate2D?) {
        stopWalking()
        guard let origin = spoofed ?? start else {
            teleport(to: target)
            return
        }
        walkTarget = target
        walkPosition = origin
        if spoofed == nil { send(origin, reportErrors: true) }

        walkTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let target = self.walkTarget, let position = self.walkPosition else { return }
                let next = Geo.step(from: position, toward: target, meters: self.walkSpeedKmh / 3.6)
                self.walkPosition = next.coordinate
                self.send(next.coordinate, reportErrors: false)
                if next.arrived {
                    self.stopWalking()
                    self.note(L("Маршрут завершён"))
                }
            }
        }
    }

    func stopWalking() {
        walkTimer?.invalidate()
        walkTimer = nil
        walkTarget = nil
        walkPosition = nil
    }

    func stop() {
        stopWalking()
        refreshTimer?.invalidate()
        refreshTimer = nil
        let session = self.session
        self.session = nil
        phase = .working
        status = L("Сбрасываю геопозицию…")
        queue.async {
            try? session?.clearLocation()
            session?.disconnect()
            Task { @MainActor in
                self.spoofed = nil
                self.keeper.stop()
                self.phase = .idle
                self.status = L("Реальная геопозиция")
                self.note(L("Геопозиция сброшена"))
            }
        }
    }

    // MARK: - Device

    private func send(_ coordinate: CLLocationCoordinate2D, reportErrors: Bool) {
        guard hasPairing, let pairing = PairingStore.data else {
            fail(DeviceError(step: "Pairing file", code: -1, message: L("сначала импортируй pairing file в настройках")))
            return
        }
        if inFlight && !reportErrors { return }
        inFlight = true
        if reportErrors { phase = .working }
        keeper.start()

        let ip = deviceIP
        let existing = session
        queue.async {
            let result: Result<DeviceSession, Error> = Result {
                let active = try existing ?? DeviceSession(pairingData: pairing, deviceIP: ip)
                active.onStatus = { text in Task { @MainActor in self.status = text } }
                active.onPairingUpdated = { data in try? PairingStore.save(data) }
                do {
                    if !active.isConnected { try active.connect() }
                    try active.setLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                } catch {
                    // The channel may have died while the app was suspended:
                    // reconnect once before giving up.
                    try active.connect()
                    try active.setLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                }
                return active
            }
            Task { @MainActor in
                self.inFlight = false
                switch result {
                case .success(let active):
                    self.session = active
                    self.spoofed = coordinate
                    self.phase = .active
                    self.status = self.walkTarget == nil ? L("Геопозиция подменена") : L("Иду по маршруту")
                    self.scheduleRefresh()
                case .failure(let error):
                    self.session = nil
                    self.stopWalking()
                    if self.spoofed == nil { self.keeper.stop() }
                    self.fail(error)
                }
            }
        }
    }

    /// Re-sends the current point now and then. Cheap, and if the channel has
    /// dropped it reconnects before the phone falls back to its real location.
    private func scheduleRefresh() {
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.walkTarget == nil, let point = self.spoofed else { return }
                self.send(point, reportErrors: false)
            }
        }
    }

    private func dropSession() {
        let old = session
        session = nil
        queue.async { old?.disconnect() }
    }

    private func fail(_ error: Error) {
        phase = .failed
        status = error.localizedDescription
        note(L("Ошибка: %@", "\(error.localizedDescription)"))
    }

    private func note(_ text: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        log.insert("\(time)  \(text)", at: 0)
        if log.count > 100 { log.removeLast() }
    }
}

enum Geo {
    /// Moves `meters` from `start` toward `target` along the great circle.
    static func step(from start: CLLocationCoordinate2D, toward target: CLLocationCoordinate2D,
                     meters: Double) -> (coordinate: CLLocationCoordinate2D, arrived: Bool) {
        let a = CLLocation(latitude: start.latitude, longitude: start.longitude)
        let b = CLLocation(latitude: target.latitude, longitude: target.longitude)
        let distance = a.distance(from: b)
        if distance <= meters { return (target, true) }

        let radius = 6_371_000.0
        let lat1 = start.latitude * .pi / 180, lon1 = start.longitude * .pi / 180
        let lat2 = target.latitude * .pi / 180, lon2 = target.longitude * .pi / 180
        let bearing = atan2(sin(lon2 - lon1) * cos(lat2),
                            cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(lon2 - lon1))
        let delta = meters / radius
        let lat = asin(sin(lat1) * cos(delta) + cos(lat1) * sin(delta) * cos(bearing))
        let lon = lon1 + atan2(sin(bearing) * sin(delta) * cos(lat1), cos(delta) - sin(lat1) * sin(lat))
        return (CLLocationCoordinate2D(latitude: lat * 180 / .pi, longitude: lon * 180 / .pi), false)
    }
}
