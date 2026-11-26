import MapKit
import SwiftUI

/// Full-screen map with floating glass controls and a persistent bottom sheet,
/// laid out like Find My.
struct ContentView: View {
    @EnvironmentObject private var controller: LocationController
    @EnvironmentObject private var favorites: FavoritesStore
    @StateObject private var model = MapModel()

    var body: some View {
        MapReader { proxy in
            Map(position: $model.camera) {
                UserAnnotation()
                if let spoofed = controller.spoofed {
                    Annotation(L("Сейчас"), coordinate: spoofed) {
                        SpoofedPin(walking: controller.walkTarget != nil)
                    }
                }
                if let target = controller.walkTarget {
                    Marker(L("Цель"), systemImage: "flag.checkered", coordinate: target).tint(.orange)
                }
                if let selected = model.selected {
                    Marker(model.selectedTitle ?? L("Точка"), systemImage: "mappin", coordinate: selected).tint(.red)
                }
                ForEach(favorites.items) { item in
                    Annotation(item.name, coordinate: item.coordinate) {
                        Image(systemName: "star.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.yellow, in: Circle())
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(model.style.mapStyle)
            .mapControls { MapCompass(); MapScaleView() }
            .onTapGesture { point in
                if let coordinate = proxy.convert(point, from: .local) {
                    model.select(coordinate)
                }
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) { mapButtons }
        .overlay(alignment: .top) { statusPill }
        .sheet(isPresented: .constant(true)) {
            ControlSheet()
                .environmentObject(model)
                .environmentObject(controller)
                .environmentObject(favorites)
                .presentationDetents([MapModel.collapsed, .medium, .large], selection: $model.detent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
        .onAppear { controller.requestLocationAccess() }
    }

    // MARK: - Floating controls

    private var mapButtons: some View {
        GlassEffectContainer {
            VStack(spacing: 0) {
                Menu {
                    Picker(L("Карта"), selection: $model.style) {
                        ForEach(MapModel.Style.allCases, id: \.self) { style in
                            Label(style.title, systemImage: style.icon).tag(style)
                        }
                    }
                } label: {
                    Image(systemName: model.style.icon)
                        .frame(width: 44, height: 44)
                }
                Divider().frame(width: 28)
                Button {
                    if let spoofed = controller.spoofed {
                        model.focus(on: spoofed, select: false)
                    } else {
                        withAnimation(.smooth) { model.camera = .userLocation(fallback: .automatic) }
                    }
                } label: {
                    Image(systemName: controller.spoofed == nil ? "location" : "location.fill")
                        .frame(width: 44, height: 44)
                }
            }
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.primary)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
        }
        .padding(.trailing, 14)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var statusPill: some View {
        if controller.phase != .idle {
            HStack(spacing: 8) {
                StatusDot(phase: controller.phase)
                Text(pillText)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if controller.phase == .working {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassEffect(.regular, in: .capsule)
            .padding(.top, 6)
            .frame(maxWidth: 240)
            .transition(.move(edge: .top).combined(with: .opacity))
            .animation(.smooth, value: controller.phase)
        }
    }

    private var pillText: String {
        switch controller.phase {
        case .idle: ""
        case .working: L("Подключение…")
        case .active: controller.walkTarget == nil ? L("Геопозиция подменена") : L("В пути")
        case .failed: L("Ошибка")
        }
    }
}

/// Pulsing blue dot for the simulated location.
private struct SpoofedPin: View {
    let walking: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(.blue.opacity(0.25))
                .frame(width: 44, height: 44)
                .scaleEffect(pulse ? 1.2 : 0.7)
                .opacity(pulse ? 0 : 1)
            Circle()
                .fill(.blue)
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.25), radius: 3)
            if walking {
                Image(systemName: "figure.walk")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

struct StatusDot: View {
    let phase: LocationController.Phase

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
    }

    private var color: Color {
        switch phase {
        case .idle: .gray
        case .working: .yellow
        case .active: .green
        case .failed: .red
        }
    }
}
