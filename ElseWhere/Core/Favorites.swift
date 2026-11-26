import CoreLocation
import Foundation

struct Favorite: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

final class FavoritesStore: ObservableObject {
    @Published private(set) var items: [Favorite] = []
    private let key = "favorites"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Favorite].self, from: data) {
            items = decoded
        }
    }

    func add(name: String, coordinate: CLLocationCoordinate2D) {
        items.append(Favorite(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude))
        persist()
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
    }
}
