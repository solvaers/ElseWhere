import SwiftUI

struct FavoritesTab: View {
    @EnvironmentObject private var model: MapModel
    @EnvironmentObject private var favorites: FavoritesStore

    var body: some View {
        // Same ScrollView + header structure as the other tabs, so the title
        // sits at the same height.
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetHeader(title: L("Избранное")) { EmptyView() }

                if favorites.items.isEmpty {
                    GlassCard {
                        HStack(spacing: 12) {
                            Image(systemName: "star")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.yellow)
                                .frame(width: 24)
                            Text(L("Выбери точку на карте и нажми ☆."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    GlassCard {
                        ForEach(Array(favorites.items.enumerated()), id: \.element.id) { index, item in
                            row(item)
                            if index < favorites.items.count - 1 { Divider() }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ item: Favorite) -> some View {
        Button {
            model.focus(on: item.coordinate)
            model.tab = .place
            model.detent = .medium
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "star.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(.yellow.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).foregroundStyle(.primary)
                    Text(String(format: "%.5f, %.5f", item.latitude, item.longitude))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("Удалить"), systemImage: "trash", role: .destructive) {
                if let index = favorites.items.firstIndex(of: item) {
                    favorites.remove(at: IndexSet(integer: index))
                }
            }
        }
    }
}
