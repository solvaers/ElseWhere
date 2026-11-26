import SwiftUI

@main
struct ElseWhereApp: App {
    @StateObject private var controller = LocationController()
    @StateObject private var favorites = FavoritesStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .environmentObject(favorites)
                .onOpenURL { url in
                    if url.isFileURL { controller.importPairing(from: url) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { controller.checkDocumentsFolder() }
                }
        }
    }
}
