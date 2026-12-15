import SwiftUI

enum AppPreferences {
    static let defaults = ProcessInfo.processInfo.arguments.contains("--ui-testing")
        ? UserDefaults(suiteName: "org.flamingo.local.uitests")! : UserDefaults.standard
}

@main @MainActor struct FlamingoApp: App {
    @State private var library: LibraryStore
    @State private var player: PlayerStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        PlayerPreferences.register()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { DemoLibrary.prepare() }
        #endif
        let deferred = !ProcessInfo.processInfo.arguments.contains("--ui-testing")
        let store = LibraryStore(deferred: deferred)
        _library = State(initialValue: store)
        _player = State(initialValue: PlayerStore(library: store, deferred: deferred))
    }
    var body: some Scene {
        WindowGroup {
            RootView().environment(library).environment(player).tint(MusicDesign.accent)
                .font(MusicTypography.body)
                .defaultAppStorage(AppPreferences.defaults)
                .task { await library.bootstrap(player: player) }
                .task(id: library.loaded && scenePhase == .active) {
                    guard library.loaded, scenePhase == .active, AppPreferences.defaults.bool(forKey: "autoScanMusic") else { return }
                    do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                    await library.scanMusic(quiet: true)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    player.stopArtworkPrefetch()
                    ArtworkCache.shared.purge()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { PlayerHaptics.shared.releaseResources() }
                    player.synchronizeSystemPlayback()
                    if phase != .active { player.persistQueue(); Task { await library.saveNow() } }
                }
        }
    }
}
