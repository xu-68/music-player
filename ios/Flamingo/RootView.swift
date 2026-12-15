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
                        .padding(12).modifier(DockGlassStyle()).padding().accessibilityLabel("正在扫描 \(library.importProgress)")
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
            .onChange(of: library.membershipRevision) { _, _ in player.reconcileLibrary() }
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

// Keep the material stationary. Only the highlight and label transforms move.
private struct MusicTabBar: View {
    @Binding var selection: MusicTab
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var direction
    @GestureState private var touch: Touch?

    private struct Touch: Equatable {
        let index: CGFloat
        let sliding: Bool
    }

    private func position(_ value: DragGesture.Value, unit: CGFloat) -> Touch? {
        let x = value.location.x
        let y = value.location.y
        let count = CGFloat(MusicTab.allCases.count)
        guard unit > 0, x >= -12, x <= unit * count + 12, y >= -12, y <= 60 else { return nil }
        let sliding = abs(value.translation.width) > 4
        let physical = min(count - 1, max(0, x / unit - 0.5))
        let logical = direction == .rightToLeft ? count - 1 - physical : physical
        return Touch(index: sliding && !reduced ? logical : logical.rounded(), sliding: sliding)
    }

    var body: some View {
        GeometryReader { geo in
            let tabs = MusicTab.allCases
            let unit = geo.size.width / CGFloat(tabs.count)
            let index = touch?.index ?? CGFloat(tabs.firstIndex(of: selection) ?? 0)
            let active = tabs[Int(index.rounded())]
            let held = touch != nil && !reduced
            let sign: CGFloat = direction == .rightToLeft ? -1 : 1
            let motion: Animation? = reduced ? nil : .spring(response: 0.27, dampingFraction: 0.88)
            ZStack {
                Capsule()
                    .fill(Color.primary.opacity(opaque || contrast == .increased ? 0.17 : 0.095))
                    .overlay {
                        if !opaque {
                            Capsule().strokeBorder(LinearGradient(
                                colors: [.white.opacity(held ? 0.6 : 0.36), .clear, .white.opacity(0.18)],
                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                        }
                    }
                    .frame(width: unit, height: 48)
                    .scaleEffect(x: held ? 1.055 : 1, y: held ? 1.04 : 1)
                    .animation(motion, value: held)
                    .offset(x: sign * (index - CGFloat(tabs.count - 1) / 2) * unit)
                    .animation(touch?.sliding == true ? nil : motion, value: index)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    ForEach(tabs, id: \.self) { tab in
                        Button { selection = tab } label: {
                            DockLabel(tab: tab)
                                .foregroundStyle(active == tab ? MusicDesign.accent : Color.secondary)
                                .scaleEffect(!reduced && active == tab ? (held ? 1.075 : 1.035) : 1)
                                .animation(motion, value: active)
                                .animation(motion, value: held)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tab-\(tab)")
                        .accessibilityAddTraits(selection == tab ? .isSelected : [])
                    }
                }
            }
            .contentShape(Rectangle())
            .onChange(of: active) { _, _ in
                if touch?.sliding == true { PlayerHaptics.shared.discreteSelection() }
            }
            // One recognizer handles tap and slide. Buttons retain accessibility actions.
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .updating($touch) { value, state, _ in
                    state = position(value, unit: unit)
                }
                .onEnded { value in
                    guard let end = position(value, unit: unit) else { return }
                    let target = tabs[Int(end.index.rounded())]
                    if target != selection { selection = target }
                })
        }
        .frame(height: 48)
        .padding(4)
        .modifier(DockGlassStyle())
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
                    ArtworkView(track: player.current, pixels: 160, radius: 7)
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
