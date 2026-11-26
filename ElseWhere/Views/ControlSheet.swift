import SwiftUI

/// The persistent bottom sheet. A system TabView gives the floating Liquid
/// Glass tab bar that sits over the content, as in Find My.
struct ControlSheet: View {
    @EnvironmentObject private var model: MapModel

    var body: some View {
        TabView(selection: $model.tab) {
            Tab(MapModel.Tab.place.title, systemImage: MapModel.Tab.place.icon, value: MapModel.Tab.place) {
                PlaceTab().tabBarBlur()
            }
            Tab(MapModel.Tab.favorites.title, systemImage: MapModel.Tab.favorites.icon, value: MapModel.Tab.favorites) {
                FavoritesTab().tabBarBlur()
            }
            Tab(MapModel.Tab.device.title, systemImage: MapModel.Tab.device.icon, value: MapModel.Tab.device) {
                DeviceTab().tabBarBlur()
            }
        }
    }
}

/// Large title row used at the top of each tab, like Find My's lists.
struct SheetHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.title2.bold())
            Spacer()
            trailing
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }
}

/// Icon · title · value row used inside glass cards across all tabs.
struct InfoRow<Accessory: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            Text(verbatim: title).font(.subheadline)
            Spacer(minLength: 12)
            Text(verbatim: value)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
            accessory
        }
    }
}

extension InfoRow where Accessory == EmptyView {
    init(icon: String, tint: Color, title: String, value: String) {
        self.init(icon: icon, tint: tint, title: title, value: value) { EmptyView() }
    }
}

/// A glass card for grouping rows inside the sheet.
struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

extension View {
    /// Progressive blur under the floating tab bar, as in Find My: content
    /// scrolls into a soft frosted fade instead of meeting a hard edge.
    func tabBarBlur() -> some View {
        self
            // Keep the sheet's own Liquid Glass visible instead of the
            // opaque background TabView paints by default.
            .background(TransparentTabBackground())
            .scrollContentBackground(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
    }
}

/// SwiftUI's TabView paints an opaque system background behind each tab.
/// This finds the hosting UITabBarController and clears those backgrounds so
/// the sheet's glass and the map behind it show through.
private struct TransparentTabBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async { clear(from: view) }
    }

    private func clear(from view: UIView) {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let tabs = next as? UITabBarController {
                tabs.view.backgroundColor = .clear
                for child in tabs.children { clearTree(child) }
                return
            }
            responder = next
        }
    }

    private func clearTree(_ controller: UIViewController) {
        controller.view.backgroundColor = .clear
        for child in controller.children { clearTree(child) }
    }
}
