import CoreLocation
import MapKit
import SwiftUI

/// UI state shared by the map and the bottom sheet.
@MainActor
final class MapModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case place, favorites, device
        var id: String { rawValue }

        var title: String {
            switch self {
            case .place: L("Место")
            case .favorites: L("Избранное")
            case .device: L("Устройство")
            }
        }

        var icon: String {
            switch self {
            case .place: "mappin.and.ellipse"
            case .favorites: "star.fill"
            case .device: "iphone.gen3"
            }
        }
    }

    enum Style: CaseIterable {
        case standard, hybrid, imagery

        var mapStyle: MapStyle {
            switch self {
            case .standard: .standard(elevation: .realistic)
            case .hybrid: .hybrid(elevation: .realistic)
            case .imagery: .imagery(elevation: .realistic)
            }
        }

        var title: String {
            switch self {
            case .standard: L("Схема")
            case .hybrid: L("Гибрид")
            case .imagery: L("Спутник")
            }
        }

        var icon: String {
            switch self {
            case .standard: "map"
            case .hybrid: "map.fill"
            case .imagery: "globe.europe.africa.fill"
            }
        }
    }

    static let collapsed: PresentationDetent = .height(206)

    @Published var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @Published var selected: CLLocationCoordinate2D? {
        didSet { lookUpAddress() }
    }
    @Published private(set) var selectedTitle: String?
    @Published private(set) var selectedSubtitle: String?
    @Published var tab: Tab = .place
    @Published var detent: PresentationDetent = MapModel.collapsed
    @Published var style: Style = .standard

    private let geocoder = CLGeocoder()

    func focus(on coordinate: CLLocationCoordinate2D, select: Bool = true) {
        if select { selected = coordinate }
        withAnimation(.smooth) {
            camera = .region(MKCoordinateRegion(center: coordinate,
                                                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)))
        }
    }

    func select(_ coordinate: CLLocationCoordinate2D) {
        selected = coordinate
        tab = .place
        if detent == MapModel.collapsed { detent = .medium }
    }

    private func lookUpAddress() {
        geocoder.cancelGeocode()
        selectedTitle = nil
        selectedSubtitle = nil
        guard let selected else { return }
        let location = CLLocation(latitude: selected.latitude, longitude: selected.longitude)
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            Task { @MainActor in
                guard let self, let place = placemarks?.first else { return }
                self.selectedTitle = place.name ?? place.locality
                self.selectedSubtitle = [place.locality, place.administrativeArea, place.country]
                    .compactMap { $0 }
                    .filter { $0 != self.selectedTitle }
                    .joined(separator: ", ")
            }
        }
    }
}
