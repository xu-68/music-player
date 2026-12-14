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
    @State private var liftingMini = false
    @GestureState private var trackingMini = false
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
        GlassCluster(spacing: 4) {
            dockControls
        }
    }

    private var dockControls: some View {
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
        // Track from the stable root; the compact bar fades out beneath the finger.
        .simultaneousGesture(DragGesture(minimumDistance: 9, coordinateSpace: .named("player-root"))
            .updating($trackingMini) { value, active, _ in
                if compactFrame.contains(value.startLocation) && player.current != nil &&
                    (liftingMini || presentation.phase == .collapsed) { active = true }
            }
            .onChanged { value in
                guard !reduceMotion, player.current != nil, miniPlayerFrame != nil else { return }
                if !liftingMini {
                    guard presentation.phase == .collapsed, compactFrame.contains(value.startLocation),
                          -value.translation.height > abs(value.translation.width) else { return }
                    liftingMini = true
                }
                presentation.drag(translation: value.translation.height, travel: compactFrame.minY - fullFrame.minY)
            }
            .onEnded { value in
                guard liftingMini else { return }
                liftingMini = false
                presentation.endDrag(predictedTranslation: value.predictedEndTranslation.height,
                                     travel: compactFrame.minY - fullFrame.minY, reduceMotion: reduceMotion,
                                     velocity: value.velocity.height)
            })
        .onChange(of: trackingMini) { _, active in
            if !active && liftingMini {
                liftingMini = false
                if presentation.phase == .dragging { closePlayer() }
            }
        }
        .onChange(of: geometry.size) { _, _ in
            if presentation.phase == .dragging {
                liftingMini = false
                presentation.settle(expanded: presentation.progress >= 0.5, reduceMotion: reduceMotion)
            }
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
            .onChange(of: player.current?.id) { _, id in if id == nil { liftingMini = false; presentation.reset() } }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active, presentation.phase == .dragging {
                    liftingMini = false
                    presentation.settle(expanded: presentation.progress >= 0.5, reduceMotion: true)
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

private struct DockLabel: View {
    let tab: MusicTab
    var body: some View {
        VStack(spacing: 2) {
            Group {
                if tab == .library { LibraryTabIcon().frame(width: 22, height: 25) }
                else { Image(systemName: tab.symbol).font(.system(size: 23, weight: .semibold)) }
            }.frame(height: 25).accessibilityHidden(true)
            Text(tab.rawValue).font(MusicTypography.tabLabel)
        }
        .frame(maxWidth: .infinity).frame(height: 48)
    }
}

// One moving mask reveals the magnified labels. The hit targets never move.
private struct TabLens: AnimatableModifier {
    var index: CGFloat
    var held: CGFloat
    let reduced: Bool
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(index, held) }
        set { index = newValue.first; held = newValue.second }
    }
    func body(content: Content) -> some View {
        GeometryReader { geo in
            let count = CGFloat(MusicTab.allCases.count)
            let unit = geo.size.width / count
            let i = min(count - 1, max(0, index))
            let center = (direction == .rightToLeft ? count - i - 0.5 : i + 0.5) * unit
            let travel = reduced ? 0 : abs(sin(i * .pi))
            let width = unit * (1 + 0.09 * travel + 0.04 * held)
            let height = 48 - 2 * travel + 2 * held
            let lens = Capsule().frame(width: width, height: height)
                .position(x: center, y: 24)
            ZStack {
                content.mask {
                    Rectangle().overlay { lens.blendMode(.destinationOut) }.compositingGroup()
                }
                Group {
                Color.primary.opacity(opaque ? 0.15 : 0.085).mask { lens }
                if !opaque {
                    Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .clear, .white.opacity(0.18)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                        .frame(width: width, height: height).position(x: center, y: 24)
                }
                HStack(spacing: 0) {
                    ForEach(MusicTab.allCases, id: \.self) { tab in DockLabel(tab: tab) }
                }
                .foregroundStyle(MusicDesign.accent)
                .scaleEffect(reduced ? 1 : 1.035 + 0.045 * travel + 0.04 * held,
                             anchor: UnitPoint(x: center / max(1, geo.size.width), y: 0.5))
                .mask { lens }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct MusicTabBar: View {
    @Binding var selection: MusicTab
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var direction
    @GestureState private var drag: CGFloat?
    private var selected: CGFloat { CGFloat(MusicTab.allCases.firstIndex(of: selection) ?? 0) }

    private func index(_ x: CGFloat, width: CGFloat) -> CGFloat {
        let count = CGFloat(MusicTab.allCases.count)
        let local = direction == .rightToLeft ? width - x : x
        return min(count - 1, max(0, local * count / max(1, width) - 0.5))
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(MusicTab.allCases, id: \.self) { tab in
                    Button { selection = tab } label: {
                        DockLabel(tab: tab).contentShape(Rectangle())
                    }
                    .buttonStyle(TabPressStyle())
                    .accessibilityIdentifier("tab-\(tab)")
                    .accessibilityAddTraits(selection == tab ? .isSelected : [])
                }
            }
            .foregroundStyle(.secondary)
            .modifier(TabLens(index: drag ?? selected, held: reduced || drag == nil ? 0 : 1, reduced: reduced))
            .animation(reduced || drag != nil ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: drag ?? selected)
            .animation(reduced ? nil : PlayerMotion.control, value: drag == nil)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 6)
                .updating($drag) { value, state, transaction in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    transaction.animation = nil
                    state = index(value.location.x, width: geo.size.width)
                }
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    let target = Int(index(value.location.x, width: geo.size.width).rounded())
                    selection = MusicTab.allCases[target]
                })
        }
        .frame(height: 48)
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
            }.buttonStyle(GlassPress()).accessibilityIdentifier("mini-player")
            Button(action: player.toggle) { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(MusicTypography.title).frame(width: 44, height: 44)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace)) }
                .foregroundStyle(.primary).accessibilityLabel(player.isPlaying ? "暂停" : "播放").accessibilityIdentifier("mini-player-play-pause")
            Button { if player.next() { PlayerHaptics.shared.discreteSelection() } } label: {
                Image(systemName: "forward.fill").font(.system(size: 22)).frame(width: 44, height: 44)
            }.foregroundStyle(.primary).accessibilityLabel("下一曲").accessibilityIdentifier("mini-player-next").disabled(!player.canGoNext)
        }.buttonStyle(GlassPress(compact: true)).padding(.leading, 10).padding(.trailing, 8).frame(height: 58)
            .modifier(DockGlassStyle(interactive: true))
            .accessibilityAction(named: Text("展开播放器")) { open() }

    }
}
