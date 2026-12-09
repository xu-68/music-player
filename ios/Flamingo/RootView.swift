import FlamingoCore
import SwiftUI
import UIKit

enum MusicTab: String, CaseIterable, Hashable {
    case home = "主页"
    case library = "资料库"
    case search = "搜索"

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.stack.fill"
        case .search: return "magnifyingglass"
        }
    }
}

struct RootView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab = MusicTab.home
    @State private var presentation = PlayerPresentation()
    @State private var pendingNavigation: LibraryDestination?
    @State private var settings = false
    @State private var libraryPath: [LibraryDestination] = []

    private func expandPlayer() {
        presentation.expand(reduceMotion: reduceMotion)
    }

    private func closePlayer() {
        presentation.collapse(reduceMotion: reduceMotion)
    }

    var body: some View {
        @Bindable var library = library
        @Bindable var player = player

        PlayerSheetHost(
            presentation: presentation,
            hasCurrentTrack: player.current != nil,
            currentArtworkFilename: player.current?.artworkFilename,
            reduceMotion: reduceMotion
        ) {
            mainTabShell
        } playerContent: {
            NowPlayingView(
                presentation: presentation,
                close: closePlayer
            )
            .environment(library)
            .environment(player)
            .tint(MusicDesign.accent)
        }
        .ignoresSafeArea()
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(item: $library.playlistAddition) { request in PlaylistAdditionView(request: request) }
        .overlay(alignment: .top) {
            if library.importing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(library.importProgress.isEmpty ? "正在扫描媒体库…" : library.importProgress)
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.top, 8)
                .accessibilityLabel("正在扫描 \(library.importProgress)")
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: library.importing)
        .alert("资料库", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
            Button("好") { library.errorMessage = nil }
        } message: { Text(library.errorMessage ?? "") }
        .alert("扫描完成", isPresented: Binding(get: { library.importMessage != nil }, set: { if !$0 { library.importMessage = nil } })) {
            Button("好") { library.importMessage = nil }
        } message: { Text(library.importMessage ?? "") }
        .alert("播放失败", isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })) {
            Button("好") { player.errorMessage = nil }
        } message: { Text(player.errorMessage ?? "") }
        .onChange(of: library.revision) { _, _ in player.reconcileLibrary() }
        .onChange(of: player.current?.id) { _, id in
            if id == nil { presentation.reset() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, presentation.phase == .dragging {
                presentation.expand(reduceMotion: true)
            }
        }
        .onChange(of: library.navigationTarget) { _, target in
            guard let target else { return }
            library.navigationTarget = nil
            if presentation.isPresented {
                pendingNavigation = target
                closePlayer()
            } else {
                tab = .library
                libraryPath = [target]
            }
        }
        .onChange(of: presentation.phase) { _, phase in
            if phase == .collapsed, let target = pendingNavigation {
                pendingNavigation = nil
                tab = .library
                libraryPath = [target]
            }
        }
    }

    /// Classic iOS 18 Apple Music shell: genuine native TabView + frosted floating MiniPlayer above TabBar.
    private var mainTabShell: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                NavigationStack {
                    HomeView(settingsAction: { settings = true })
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    miniPlayerSpacer
                }
                .tabItem {
                    Label(MusicTab.home.rawValue, systemImage: MusicTab.home.symbol)
                        .accessibilityIdentifier("tab-home")
                }
                .tag(MusicTab.home)

                NavigationStack(path: $libraryPath) {
                    LibraryView(settingsAction: { settings = true })
                        .navigationDestination(for: LibraryDestination.self) { destination in
                            switch destination {
                            case .artist(let name): ArtistDetailView(artist: name)
                            case .album(let key): AlbumDetailView(albumKey: key)
                            }
                        }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    miniPlayerSpacer
                }
                .tabItem {
                    Label(MusicTab.library.rawValue, systemImage: MusicTab.library.symbol)
                        .accessibilityIdentifier("tab-library")
                }
                .tag(MusicTab.library)

                NavigationStack {
                    SearchView()
                        .navigationDestination(for: LibraryDestination.self) { destination in
                            switch destination {
                            case .artist(let name): ArtistDetailView(artist: name)
                            case .album(let key): AlbumDetailView(albumKey: key)
                            }
                        }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    miniPlayerSpacer
                }
                .tabItem {
                    Label(MusicTab.search.rawValue, systemImage: MusicTab.search.symbol)
                        .accessibilityIdentifier("tab-search")
                }
                .tag(MusicTab.search)
            }
            .tint(MusicDesign.accent)

            if player.current != nil {
                MiniPlayer(
                    open: expandPlayer,
                    hideArtwork: presentation.hideArtworkForFlight,
                    onFrameChange: { presentation.miniPlayerFrameInWindow = $0 },
                    onArtworkFrameChange: { presentation.compactArtworkFrameInWindow = $0 }
                )
                .padding(.horizontal, 12)
                // Classic iOS 18 positioning: sits cleanly 8pt above the 49pt native UITabBar.
                .padding(.bottom, 57)
                .opacity(presentation.isPresented ? 0 : 1)
                .allowsHitTesting(!presentation.isPresented)
                .accessibilityHidden(presentation.isPresented)
            }
        }
    }

    @ViewBuilder private var miniPlayerSpacer: some View {
        if player.current != nil {
            Color.clear.frame(height: 68).allowsHitTesting(false)
        }
    }
}

/// Classic iOS 18 Apple Music floating frosted MiniPlayer:
/// - 56pt height, 14pt continuous corners, `.regularMaterial` frosted glass + ambient shadow
/// - Supports tap to expand, upward drag to interactively expand (via PlayerSheetHost),
///   and horizontal left/right swipe to skip tracks with haptic feedback.
struct MiniPlayer: View {
    var open: () -> Void
    var hideArtwork: Bool
    var onFrameChange: (CGRect) -> Void
    var onArtworkFrameChange: (CGRect) -> Void

    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var horizontalDrag: CGFloat = 0

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    ArtworkView(track: player.current, radius: 7, tier: .thumbnail)
                        .frame(width: 40, height: 40)
                        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                        .opacity(hideArtwork ? 0 : 1)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onArtworkFrameChange($0) }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.current?.title ?? "未在播放")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let artist = player.current?.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(x: horizontalDrag * 0.25)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: player.current?.id)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mini-player")

            HStack(spacing: 2) {
                Button {
                    player.toggle()
                    PlayerHaptics.shared.discreteSelection()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 38, height: 44)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                .buttonStyle(PressStyle())
                .foregroundStyle(.primary)
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                .accessibilityIdentifier("mini-player-play-pause")

                Button {
                    if player.next() { PlayerHaptics.shared.discreteSelection() }
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 38, height: 44)
                }
                .buttonStyle(PressStyle())
                .foregroundStyle(.primary)
                .opacity(player.canGoNext ? 1 : 0.35)
                .disabled(!player.canGoNext)
                .accessibilityLabel("下一曲")
                .accessibilityIdentifier("mini-player-next")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(height: 56)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? .white.opacity(0.10) : .black.opacity(0.06),
                            lineWidth: 0.5
                        )
                }
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.36 : 0.14),
                    radius: 16,
                    x: 0,
                    y: 6
                )
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrameChange($0) }
        .simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                    horizontalDrag = max(-54, min(54, value.translation.width))
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let isHorizontal = abs(dx) > abs(value.translation.height) * 1.2
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        horizontalDrag = 0
                    }
                    guard isHorizontal, abs(dx) > 48 else { return }
                    if dx < 0 {
                        if player.next() { PlayerHaptics.shared.discreteSelection() }
                    } else {
                        if player.previous() { PlayerHaptics.shared.discreteSelection() }
                    }
                }
        )
    }
}
