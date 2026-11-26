import MapKit
import SwiftUI

struct PlaceTab: View {
    @EnvironmentObject private var model: MapModel
    @EnvironmentObject private var controller: LocationController
    @EnvironmentObject private var favorites: FavoritesStore

    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @FocusState private var searchFocused: Bool

    private static let speeds: [(title: String, icon: String, kmh: Double)] = [
        (L("Пешком"), "figure.walk", 5),
        (L("Бегом"), "figure.run", 10),
        (L("Велосипед"), "bicycle", 18),
        (L("Авто"), "car.fill", 60),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetHeader(title: L("Место")) { EmptyView() }

                searchField.padding(.horizontal, 16)

                if !results.isEmpty {
                    searchResults.padding(.horizontal, 16)
                } else {
                    locationCard.padding(.horizontal, 16)
                    if model.selected != nil {
                        selectionCard.padding(.horizontal, 16)
                    }
                    if !favorites.items.isEmpty && model.detent != MapModel.collapsed {
                        favoritesStrip
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("Место, адрес или координаты"), text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(search)
            if !query.isEmpty {
                Button {
                    query = ""
                    results = []
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glassEffect(.regular, in: .capsule)
        .onChange(of: searchFocused) { _, focused in
            if focused { model.detent = .large }
        }
    }

    private var searchResults: some View {
        GlassCard {
            ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                Button {
                    model.focus(on: item.location.coordinate)
                    results = []
                    searchFocused = false
                    model.detent = .medium
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.name ?? "").foregroundStyle(.primary)
                        if let address = item.address?.shortAddress ?? item.address?.fullAddress {
                            Text(verbatim: address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if index < results.count - 1 { Divider() }
            }
        }
    }

    /// Coordinates typed into the search box jump straight to that point.
    private func search() {
        guard !query.isEmpty else { return }
        if let coordinate = Self.coordinate(from: query) {
            model.focus(on: coordinate)
            searchFocused = false
            model.detent = .medium
            return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        MKLocalSearch(request: request).start { response, _ in
            results = Array((response?.mapItems ?? []).prefix(8))
        }
    }

    private static func coordinate(from text: String) -> CLLocationCoordinate2D? {
        let parts = text
            .replacingOccurrences(of: ";", with: ",")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .compactMap { Double($0) }
        guard parts.count == 2, (-90...90).contains(parts[0]), (-180...180).contains(parts[1]) else { return nil }
        return CLLocationCoordinate2D(latitude: parts[0], longitude: parts[1])
    }

    // MARK: - Cards

    /// Current state at a glance, in the same row style as the Device tab.
    private var locationCard: some View {
        GlassCard {
            if !controller.hasPairing {
                InfoRow(icon: "link.badge.plus", tint: .orange, title: L("Сопряжение"), value: L("Нет")) {
                    Button(L("Перейти")) { model.tab = .device }
                        .buttonStyle(.glass)
                        .controlSize(.regular)
                }
            } else {
                InfoRow(icon: controller.spoofed == nil ? "location" : "location.fill",
                        tint: tint, title: L("Геопозиция"), value: locationValue)
                if controller.spoofed != nil {
                    HStack(spacing: 10) {
                        if controller.walkTarget != nil {
                            Button { controller.stopWalking() } label: {
                                Label(L("Стоп"), systemImage: "pause.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                        }
                        Button(role: .destructive) { controller.stop() } label: {
                            Label(L("Вернуть настоящую"), systemImage: "location.slash").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .tint(.red)
                    }
                    .controlSize(.extraLarge)
                }
            }
        }
    }

    private var tint: Color {
        switch controller.phase {
        case .idle: .secondary
        case .working: .yellow
        case .active: .green
        case .failed: .red
        }
    }

    private var locationValue: String {
        if let spoofed = controller.spoofed {
            return controller.walkTarget == nil
                ? String(format: "%.4f, %.4f", spoofed.latitude, spoofed.longitude)
                : L("В пути")
        }
        switch controller.phase {
        case .working: return L("Подключение…")
        case .failed: return L("Ошибка")
        default: return L("Настоящая")
        }
    }

    private var favoritesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Избранное"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(favorites.items) { item in
                        Button {
                            model.focus(on: item.coordinate)
                        } label: {
                            Label {
                                Text(verbatim: item.name).lineLimit(1)
                            } icon: {
                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                            }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var selectionCard: some View {
        GlassCard {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.selectedTitle ?? L("Выбранная точка"))
                        .font(.headline)
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                Button(L("В избранное"), systemImage: isFavorite ? "star.fill" : "star") { toggleFavorite() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(isFavorite ? .yellow : nil)
            }

            HStack(spacing: 10) {
                Button {
                    if let selected = model.selected { controller.teleport(to: selected) }
                } label: {
                    Label(L("Сюда"), systemImage: "location.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)

                Menu {
                    ForEach(Self.speeds, id: \.kmh) { speed in
                        Button {
                            controller.walkSpeedKmh = speed.kmh
                            if let selected = model.selected { controller.walk(to: selected, from: nil) }
                        } label: {
                            Label(L("%@ · %@ км/ч", speed.title, "\(Int(speed.kmh))"), systemImage: speed.icon)
                        }
                    }
                } label: {
                    Label(L("Маршрут"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(controller.spoofed == nil)
            }
            .controlSize(.extraLarge)
            .disabled(controller.phase == .working)
        }
    }

    private var subtitle: String {
        guard let selected = model.selected else { return "" }
        let coords = String(format: "%.5f, %.5f", selected.latitude, selected.longitude)
        if let place = model.selectedSubtitle, !place.isEmpty { return "\(place) · \(coords)" }
        return coords
    }

    private var isFavorite: Bool {
        guard let selected = model.selected else { return false }
        return favorites.items.contains {
            abs($0.latitude - selected.latitude) < 0.00001 && abs($0.longitude - selected.longitude) < 0.00001
        }
    }

    private func toggleFavorite() {
        guard let selected = model.selected else { return }
        if let index = favorites.items.firstIndex(where: {
            abs($0.latitude - selected.latitude) < 0.00001 && abs($0.longitude - selected.longitude) < 0.00001
        }) {
            favorites.remove(at: IndexSet(integer: index))
        } else {
            favorites.add(name: model.selectedTitle ?? L("Точка"), coordinate: selected)
        }
    }
}
