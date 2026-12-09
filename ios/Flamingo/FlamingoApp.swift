import SwiftUI

enum AppPreferences {
    static let isUITesting = ProcessInfo.processInfo.arguments.contains("--ui-testing")
    static let defaults = isUITesting
        ? UserDefaults(suiteName: "org.flamingo.local.uitests")! : UserDefaults.standard
}

@main @MainActor struct FlamingoApp: App {
    @State private var library: LibraryStore
    @State private var player: PlayerStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        PlayerPreferences.register()
        #if DEBUG
        if AppPreferences.isUITesting { DemoLibrary.prepare() }
        #endif
        let deferBoot = !AppPreferences.isUITesting
        let store = LibraryStore(deferLoad: deferBoot)
        _library = State(initialValue: store)
        _player = State(initialValue: PlayerStore(library: store, deferRestore: deferBoot))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(player)
                .tint(MusicDesign.accent)
                .defaultAppStorage(AppPreferences.defaults)
                .task {
                    await library.bootstrap()
                    await player.bootstrap()
                    if AppPreferences.defaults.bool(forKey: "autoScanMusic") {
                        try? await Task.sleep(for: .milliseconds(700))
                        guard !Task.isCancelled else { return }
                        await library.scanMusic(quiet: true)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active {
                        PlayerHaptics.shared.releaseResources()
                        player.persistQueue()
                        Task { await library.saveNow() }
                    } else {
                        player.synchronizeSystemPlayback()
                        if library.isLoaded && AppPreferences.defaults.bool(forKey: "autoScanMusic") {
                            Task { await library.scanMusic(quiet: true) }
                        }
                    }
                }
        }
    }
}
