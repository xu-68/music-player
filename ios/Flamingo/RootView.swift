import FlamingoCore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum MusicTab: String, CaseIterable {
    case home = "Home", library = "Library", search = "Search"
    var symbol: String { switch self { case .home: return "house.fill"; case .library: return "square.stack.fill"; case .search: return "magnifyingglass" } }
}

private struct DockFade: AnimatableModifier {
    var progress: CGFloat
    var reduced: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        content.opacity(Double(1 - (reduced ? progress : PlayerMotion.reveal(progress))))
    }
}

struct RootView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = MusicTab.home
    @State private var presentation = PlayerPresentation()
    @State private var miniPlayerFrame: CGRect?
    @State private var compactArtwork: CGRect?
    @State private var expandedArtwork: CGRect?

    private var movingArtwork: Bool {
        !reduceMotion && compactArtwork != nil && expandedArtwork != nil
            && presentation.phase != .collapsed && presentation.phase != .expanded
    }
    @State private var pendingNavigation: LibraryDestination?
    @State private var settings = false
    @State private var libraryPath: [LibraryDestination] = []

    private func expandPlayer() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        presentation.settle(expanded: true, reduceMotion: reduceMotion)
    }
    private func closePlayer() { presentation.settle(expanded: false, reduceMotion: reduceMotion) }

    private var floatingDock: some View {
        VStack(spacing: 10) {
            if player.current != nil {
                MiniPlayer(open: expandPlayer, hideArtwork: movingArtwork, artworkFrame: { compactArtwork = $0 })
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named("player-root"))
                    } action: { miniPlayerFrame = $0 }
            }
            MusicTabBar(selection: $tab)
                .frame(maxWidth: 340)
        }.padding(.horizontal, 12).padding(.bottom, 6)
    }

    var body: some View {
        @Bindable var library = library
        @Bindable var player = player
        GeometryReader { geometry in
        let fullFrame = CGRect(x: 0, y: -geometry.safeAreaInsets.top, width: geometry.size.width,
                               height: geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom)
        let compactFrame = miniPlayerFrame ?? CGRect(x: 12, y: geometry.size.height - 124,
                                                     width: max(0, geometry.size.width - 24), height: 58)
        ZStack(alignment: .bottom) {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            TabView(selection: $tab) {
                NavigationStack { HomeView(settingsAction: { settings = true }) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: player.current == nil ? 78 : 146).allowsHitTesting(false) }
                    .toolbar(.hidden, for: .tabBar)
                    .tabItem { Label(MusicTab.home.rawValue, systemImage: MusicTab.home.symbol).accessibilityIdentifier("tab-home") }
                    .tag(MusicTab.home)
                NavigationStack(path: $libraryPath) {
                    LibraryView()
                        .navigationDestination(for: LibraryDestination.self) { destination in
                            switch destination {
                            case .artist(let name): ArtistDetailView(artist: name)
                            case .album(let key): AlbumDetailView(albumKey: key)
                            }
                        }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: player.current == nil ? 78 : 146).allowsHitTesting(false) }
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label(MusicTab.library.rawValue, systemImage: MusicTab.library.symbol).accessibilityIdentifier("tab-library") }
                .tag(MusicTab.library)
                NavigationStack { SongSearchView() }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: player.current == nil ? 78 : 146).allowsHitTesting(false) }
                    .toolbar(.hidden, for: .tabBar)
                    .tabItem { Label(MusicTab.search.rawValue, systemImage: MusicTab.search.symbol) }
                    .tag(MusicTab.search)
            }.tint(MusicDesign.accent)
                .overlay { Color.black.opacity(0.12 * presentation.progress).allowsHitTesting(false) }
                .accessibilityHidden(presentation.isPresented).allowsHitTesting(!presentation.isPresented)
            ZStack(alignment: .bottom) {
                DockArtworkGlow(track: player.current)
                    .frame(height: 200 + geometry.safeAreaInsets.bottom)
                    .offset(y: geometry.safeAreaInsets.bottom)
                    .allowsHitTesting(false).accessibilityHidden(true)
                floatingDock
            }.modifier(DockFade(progress: presentation.progress, reduced: reduceMotion))
                .accessibilityHidden(presentation.isPresented).allowsHitTesting(!presentation.isPresented).zIndex(1)
            if player.current != nil {
                NowPlayingView(presentation: presentation,
                               safeArea: geometry.safeAreaInsets,
                               transitionTravel: max(1, compactFrame.minY - fullFrame.minY),
                               hideArtwork: movingArtwork, artworkFrame: { expandedArtwork = $0 },
                               close: closePlayer)
                    .environment(presentation)
                    .frame(width: fullFrame.width, height: fullFrame.height)
                    .modifier(PlayerContainerTransform(progress: presentation.progress, motion: presentation,
                                                       expanded: fullFrame, compact: compactFrame,
                                                       reduceMotion: reduceMotion))
                    .allowsHitTesting(presentation.isPresented && pendingNavigation == nil).accessibilityHidden(!presentation.isPresented)
                    .zIndex(2)
            }
        }
        .overlay {
            if !reduceMotion, player.current != nil, let compactArtwork, let expandedArtwork {
                ArtworkView(track: player.current, radius: 0)
                    .modifier(PlayerArtworkTransform(progress: presentation.progress, visible: movingArtwork,
                                                      compact: compactArtwork,
                                                      expanded: expandedArtwork.offsetBy(dx: fullFrame.minX, dy: fullFrame.minY)))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .coordinateSpace(name: "player-root")
        .onChange(of: geometry.size) { _, _ in
            if presentation.phase == .dragging { presentation.settle(expanded: true, reduceMotion: reduceMotion) }
        }
        }.sheet(isPresented: $settings) { SettingsView() }
            .sheet(item: $library.playlistAddition) { request in PlaylistAdditionView(request: request) }
            .overlay(alignment: .top) {
                if library.importing {
                    HStack { ProgressView(); Text(library.importProgress).font(.footnote).lineLimit(1) }
                        .padding(12).background(.regularMaterial, in: Capsule()).padding().accessibilityLabel("正在扫描 \(library.importProgress)")
                }
            }
            .alert("资料库", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
                Button("好") { library.errorMessage = nil }
            } message: { Text(library.errorMessage ?? "") }
            .alert("扫描完成", isPresented: Binding(get: { library.importMessage != nil }, set: { if !$0 { library.importMessage = nil } })) {
                Button("好") { library.importMessage = nil }
            } message: { Text(library.importMessage ?? "") }
            .alert("播放失败", isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })) {
                Button("好") { player.errorMessage = nil }
            } message: { Text(player.errorMessage ?? "") }
            .onChange(of: library.snapshot.tracks.map(\.id)) { _, _ in player.reconcileLibrary() }
            .onChange(of: player.current?.id) { _, id in if id == nil { presentation.reset() } }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active, presentation.phase == .dragging {
                    presentation.settle(expanded: true, reduceMotion: true)
                }
            }
            .onChange(of: library.navigationTarget) { _, target in
                guard let target else { return }
                library.navigationTarget = nil
                if presentation.isPresented {
                    pendingNavigation = target
                    closePlayer()
                } else { tab = .library; libraryPath = [target] }
            }
            .onChange(of: presentation.phase) { _, phase in
                if phase == .collapsed, let target = pendingNavigation {
                    pendingNavigation = nil
                    tab = .library; libraryPath = [target]
                }
            }
    }
}

private struct MusicTabBar: View {
    @Binding var selection: MusicTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedIndex: Int { MusicTab.allCases.firstIndex(of: selection) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MusicTab.allCases, id: \.self) { destination in
                Button {
                    guard selection != destination else { return }
                    // Switch content immediately; only the dock owns the spring.
                    selection = destination
                } label: {
                    VStack(spacing: 2) {
                        Group {
                            if destination == .library {
                                LibraryTabIcon().frame(width: 22, height: 25)
                            } else {
                                Image(systemName: destination.symbol)
                                    .font(.system(size: 23, weight: .semibold))
                            }
                        }.frame(height: 25).accessibilityHidden(true)
                        Text(destination.rawValue).font(MusicTypography.tabLabel)
                    }
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .foregroundStyle(selection == destination ? MusicDesign.accent : Color.secondary)
                    .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.16), value: selection)
                    .contentShape(Capsule())
                }
                .buttonStyle(TabPressStyle())
                .accessibilityIdentifier("tab-\(destination)")
                .accessibilityAddTraits(selection == destination ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            GeometryReader { geometry in
                let itemWidth = geometry.size.width / CGFloat(MusicTab.allCases.count)
                // Keep one persistent capsule so interrupted springs retain their
                // presentation position and velocity during rapid selection changes.
                Capsule().fill(.primary.opacity(0.06))
                    .frame(width: itemWidth, height: geometry.size.height)
                    .offset(x: CGFloat(selectedIndex) * itemWidth)
                    .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: selection)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(4)
        .modifier(DockGlassStyle())
    }
}

private struct TabPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.24, dampingFraction: 0.88), value: configuration.isPressed)
    }
}

struct MiniPlayer: View {
    var open: () -> Void
    var hideArtwork: Bool
    var artworkFrame: (CGRect) -> Void
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    ArtworkView(track: player.current, radius: 7)
                        .frame(width: 38, height: 38)
                        .opacity(hideArtwork ? 0 : 1)
                        .animation(nil, value: hideArtwork)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player-root")) } action: { artworkFrame($0) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.current?.title ?? "").font(MusicTypography.compactHeadline)
                        Text(player.current?.artist ?? "").font(MusicTypography.caption)
                    }.lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : PlayerMotion.panel, value: player.current?.id)
                        .foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("mini-player")
            Button(action: player.toggle) { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(MusicTypography.title).frame(width: 44, height: 44)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace)) }
                .foregroundStyle(.primary).accessibilityLabel(player.isPlaying ? "暂停" : "播放").accessibilityIdentifier("mini-player-play-pause")
            Button { if player.next() { PlayerHaptics.shared.discreteSelection() } } label: {
                Image(systemName: "forward.fill").font(.system(size: 22)).frame(width: 44, height: 44)
            }.foregroundStyle(.primary).accessibilityLabel("下一曲").accessibilityIdentifier("mini-player-next").disabled(!player.canGoNext)
        }.buttonStyle(PressStyle()).padding(.leading, 10).padding(.trailing, 8).frame(height: 58)
            .modifier(DockGlassStyle())

    }
}
