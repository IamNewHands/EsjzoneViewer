import SwiftUI

@main
struct EsjzoneApp: App {
    @State private var store = AppStore()

    init() {
        URLCache.shared = URLCache(memoryCapacity: 120 * 1024 * 1024, diskCapacity: 600 * 1024 * 1024, diskPath: nil)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .tint(store.palette.accent)
                .preferredColorScheme(store.themeMode.colorScheme)
        }
    }
}
