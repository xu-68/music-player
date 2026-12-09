import FlamingoCore
import SwiftUI
import UniformTypeIdentifiers

private enum PlayerPanel { case artwork, lyrics, queue }

struct NowPlayingView: View {
    var presentation: PlayerPresentation
    var close: () -> Void

    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Namespace private var panelNamespace
    @State private var panel = PlayerPanel.artwork
    @State private var importingLyrics = false
    @State private var lyricsTarget: UUID?
    @State private var sleepSheet = false
    @State private var information = false
    @State private var volumeActive = false

    var body: some View {
        ZStack {
            Color(red: 0.08, green: 0.08, blue: 0.10).ignoresSafeArea()
            FlowingArtworkBackground(
                track: player.current,
                active: player.isPlaying && presentation.phase == .expanded
            )

            GeometryReader { proxy in
                let landscape = proxy.size.width > proxy.size.height
                Group {
                    if landscape {
                        landscapeLayout(size: proxy.size)
                    } else if dynamicTypeSize.isAccessibilitySize {
                        accessibilityLayout(size: proxy.size)
                    } else {
                        portraitLayout(size: proxy.size)
                    }
                }
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .fileImporter(
            isPresented: $importingLyrics,
            allowedContentTypes: [
                UTType(filenameExtension: "lrc") ?? .plainText,
                UTType(filenameExtension: "ttml") ?? .xml,
                .xml,
                .plainText
            ]
        ) { result in
            switch result {
            case .success(let url):
                if let id = lyricsTarget {
                    Task {
                        await library.importLyrics(url, for: id)
                        player.refreshLyrics()
                    }
                }
            case .failure(let error):
                library.errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $sleepSheet) {
            NavigationStack {
                SleepTimerView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { sleepSheet = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $information) { TrackInformationView(track: player.current) }
        .accessibilityAction(.escape, close)
    }

    // MARK: - Classic iOS 18 Apple Music Adaptive Portrait Layout

    private func portraitLayout(size: CGSize) -> some View {
        let horizontalPadding: CGFloat = size.width >= 414 ? 28 : 24
        let availableWidth = max(200, size.width - horizontalPadding * 2)
        let maxCoverSide = min(availableWidth, size.height * 0.46)

        return VStack(spacing: 0) {
            grabber
                .padding(.top, 2)

            if panel == .artwork {
                Spacer(minLength: 8)

                ArtworkView(track: player.current, radius: 12, tier: .full, showBorder: false)
                    .matchedGeometryEffect(id: "nowplaying-cover", in: panelNamespace)
                    .frame(width: maxCoverSide, height: maxCoverSide)
                    .scaleEffect(reduceMotion || player.isPlaying ? 1.0 : 0.78)
                    .shadow(
                        color: .black.opacity(player.isPlaying ? 0.44 : 0.22),
                        radius: player.isPlaying ? 28 : 12,
                        x: 0,
                        y: player.isPlaying ? 18 : 8
                    )
                    .animation(
                        reduceMotion ? nil : (player.isPlaying ? PlayerMotion.artworkPlay : PlayerMotion.artworkPause),
                        value: player.isPlaying
                    )
                    .opacity(presentation.hideArtworkForFlight ? 0 : 1)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        presentation.expandedArtworkFrameInWindow = $0
                    }

                Spacer(minLength: 16)

                artworkMetadataRow
                    .padding(.bottom, 16)
            } else {
                compactHeaderRow
                    .padding(.top, 4)
                    .padding(.bottom, 12)

                Group {
                    if panel == .lyrics {
                        LyricsView(isVisible: presentation.isPresented)
                            .transition(.opacity)
                    } else {
                        QueueView()
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 10)
            }

            PlaybackProgressView(presentation: presentation)
                .padding(.bottom, panel == .artwork ? 16 : 8)

            transportControls
                .padding(.bottom, panel == .artwork ? 18 : 10)

            volumeRow
                .padding(.bottom, 12)

            footerBar
                .padding(.bottom, 6)
        }
        .padding(.horizontal, horizontalPadding)
        .animation(reduceMotion ? nil : PlayerMotion.panel, value: panel)
    }

    private func landscapeLayout(size: CGSize) -> some View {
        VStack(spacing: 0) {
            grabber
            HStack(spacing: 36) {
                Group {
                    switch panel {
                    case .artwork:
                        GeometryReader { geo in
                            let side = max(120, min(geo.size.width, geo.size.height) * 0.88)
                            ArtworkView(track: player.current, radius: 12, tier: .full, showBorder: false)
                                .frame(width: side, height: side)
                                .scaleEffect(reduceMotion || player.isPlaying ? 1.0 : 0.80)
                                .shadow(color: .black.opacity(player.isPlaying ? 0.42 : 0.22), radius: player.isPlaying ? 26 : 12, y: player.isPlaying ? 16 : 8)
                                .animation(reduceMotion ? nil : (player.isPlaying ? PlayerMotion.artworkPlay : PlayerMotion.artworkPause), value: player.isPlaying)
                                .opacity(presentation.hideArtworkForFlight ? 0 : 1)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                    presentation.expandedArtworkFrameInWindow = $0
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    case .lyrics:
                        LyricsView(isVisible: presentation.isPresented)
                    case .queue:
                        QueueView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 16) {
                    artworkMetadataRow
                    PlaybackProgressView(presentation: presentation)
                    transportControls
                    volumeRow
                    footerBar
                }
                .frame(maxWidth: 380)
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 12)
        }
        .padding(.top, 4)
        .animation(reduceMotion ? nil : PlayerMotion.panel, value: panel)
    }

    private func accessibilityLayout(size: CGSize) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                grabber
                artworkMetadataRow
                if panel == .artwork {
                    ArtworkView(track: player.current, radius: 12, tier: .full, showBorder: false)
                        .frame(height: size.height * 0.42)
                } else if panel == .lyrics {
                    LyricsView(isVisible: presentation.isPresented)
                        .frame(height: size.height * 0.46)
                } else {
                    QueueView()
                        .frame(height: size.height * 0.46)
                }
                PlaybackProgressView(presentation: presentation)
                transportControls
                volumeRow
                footerBar
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }

    // MARK: - Subcomponents

    private var grabber: some View {
        Button(action: close) {
            Capsule()
                .fill(.white.opacity(0.36))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起播放器")
        .accessibilityIdentifier("close-player")
        .accessibilityValue(presentation.phase.accessibilityDescription)
    }

    private var artworkMetadataRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(
                    text: player.current?.title ?? "",
                    font: .system(size: 21, weight: .bold),
                    color: .white
                )
                artistMenu(font: .system(size: 19, weight: .regular))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            favoritePillButton
            morePillButton
        }
    }

    private var compactHeaderRow: some View {
        HStack(spacing: 12) {
            Button { panel = .artwork } label: {
                ArtworkView(track: player.current, radius: 8, tier: .thumbnail, showBorder: false)
                    .matchedGeometryEffect(id: "nowplaying-cover", in: panelNamespace)
                    .frame(width: 50, height: 50)
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回封面")

            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                artistMenu(font: .system(size: 16, weight: .regular))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            favoritePillButton
            morePillButton
        }
    }

    private func artistMenu(font: Font) -> some View {
        Menu {
            if let track = player.current {
                ForEach(library.artists(for: track), id: \.self) { name in
                    Button(name) { library.navigationTarget = .artist(name) }
                }
                Button("前往专辑", systemImage: "square.stack") {
                    library.navigationTarget = .album(track.albumKey)
                }
            }
        } label: {
            Text(player.current?.artist ?? "")
                .font(font)
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var favoritePillButton: some View {
        Button {
            if let track = player.current {
                library.toggleFavorite(track.id)
                PlayerHaptics.shared.discreteSelection()
            }
        } label: {
            Image(systemName: player.current?.isFavorite == true ? "star.fill" : "star")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.14), in: Circle())
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(player.current?.isFavorite == true ? "取消收藏" : "收藏")
    }

    private var morePillButton: some View {
        Menu {
            if let track = player.current { TrackActions(track: track) }
            Button("导入歌词", systemImage: "text.bubble") {
                lyricsTarget = player.current?.id
                importingLyrics = true
            }
            Button("睡眠定时", systemImage: "moon.zzz") { sleepSheet = true }
            Button("音频信息", systemImage: "info.circle") { information = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.14), in: Circle())
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .accessibilityLabel("更多播放选项")
    }

    private var transportControls: some View {
        HStack(spacing: 0) {
            Button {
                if player.previous() { PlayerHaptics.shared.discreteSelection() }
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 31, weight: .regular))
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
            }
            .buttonStyle(TransportPressStyle(haloSize: 60))
            .foregroundStyle(player.canGoPrevious ? .white : .white.opacity(0.35))
            .disabled(!player.canGoPrevious)
            .accessibilityLabel("上一首")

            Button {
                player.toggle()
                PlayerHaptics.shared.discreteSelection()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 44, weight: .regular))
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .buttonStyle(TransportPressStyle(haloSize: 68))
            .foregroundStyle(.white)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            .accessibilityIdentifier("player-play-pause")

            Button {
                if player.next() { PlayerHaptics.shared.discreteSelection() }
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 31, weight: .regular))
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
            }
            .buttonStyle(TransportPressStyle(haloSize: 60))
            .foregroundStyle(player.canGoNext ? .white : .white.opacity(0.35))
            .disabled(!player.canGoNext)
            .accessibilityLabel("下一首")
        }
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(volumeActive ? 0.96 : 0.52))
                .offset(x: volumeActive && !reduceMotion ? -3 : 0)
            AdaptiveSystemVolumeSlider(
                enabled: presentation.phase == .expanded && scenePhase == .active,
                trackID: player.current?.id,
                activeChanged: { active in
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                        volumeActive = active
                    }
                }
            )
            .frame(height: 36)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(volumeActive ? 0.96 : 0.52))
                .offset(x: volumeActive && !reduceMotion ? 3 : 0)
        }
        .frame(height: 36)
    }

    private var footerBar: some View {
        HStack(spacing: 0) {
            Button {
                panel = panel == .lyrics ? .artwork : .lyrics
                PlayerHaptics.shared.discreteSelection()
            } label: {
                Image(systemName: panel == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(panel == .lyrics ? Color.black.opacity(0.78) : Color.white.opacity(0.72))
                    .frame(width: 38, height: 32)
                    .background(panel == .lyrics ? .white.opacity(0.86) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(width: 48, height: 42)
            }
            .buttonStyle(PressStyle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel("歌词")
            .accessibilityIdentifier("show-lyrics")

            ZStack {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                AirPlayButton(white: true, hidesGlyph: true)
                    .frame(width: 48, height: 42)
            }
            .frame(maxWidth: .infinity)

            Button {
                panel = panel == .queue ? .artwork : .queue
                PlayerHaptics.shared.discreteSelection()
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(panel == .queue ? Color.black.opacity(0.78) : Color.white.opacity(0.72))
                    .frame(width: 38, height: 32)
                    .background(panel == .queue ? .white.opacity(0.86) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(width: 48, height: 42)
            }
            .buttonStyle(PressStyle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel("待播清单")
            .accessibilityIdentifier("show-queue")
        }
    }
}

// MARK: - Playback Progress Scrubber

private struct PlaybackProgressView: View {
    var presentation: PlayerPresentation
    @Environment(PlayerStore.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrubbing: Double?
    @State private var isScrubbing = false

    private var currentTime: Double { scrubbing ?? player.elapsed }

    var body: some View {
        VStack(spacing: 0) {
            AdaptiveProgressSlider(
                value: currentTime,
                total: player.duration,
                trackID: player.current?.id,
                enabled: presentation.phase == .expanded && scenePhase == .active,
                preview: { scrubbing = $0 },
                commit: { player.seek(to: $0); scrubbing = nil },
                cancelled: { scrubbing = nil },
                activeChanged: { active in
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                        isScrubbing = active
                    }
                }
            )
            .frame(height: 30)

            HStack {
                Text(PlaybackTime.label(currentTime))
                    .foregroundStyle(.white.opacity(isScrubbing ? 0.96 : 0.54))
                    .scaleEffect(isScrubbing && !reduceMotion ? 1.06 : 1.0, anchor: .leading)
                Spacer()
                Text("−" + PlaybackTime.label(max(0, player.duration - currentTime)))
                    .foregroundStyle(.white.opacity(isScrubbing ? 0.96 : 0.54))
                    .scaleEffect(isScrubbing && !reduceMotion ? 1.06 : 1.0, anchor: .trailing)
            }
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .frame(height: 18)
            .overlay {
                if player.current?.isLossless == true {
                    HStack(spacing: 4) {
                        LosslessMark().frame(width: 17, height: 11)
                        Text("无损").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("无损音频")
                }
            }
        }
        .onChange(of: player.current?.id) { _, _ in scrubbing = nil; isScrubbing = false }
        .onChange(of: player.duration) { _, duration in if !duration.isFinite || duration <= 0 { scrubbing = nil } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { scrubbing = nil; isScrubbing = false } }
        .onChange(of: presentation.phase) { _, phase in if phase != .expanded { scrubbing = nil; isScrubbing = false } }
        .onDisappear { scrubbing = nil; isScrubbing = false }
    }
}

private struct LosslessMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for offset in [CGFloat(0), 0.18, 0.36] {
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: (x + offset) * rect.width, y: y * rect.height)
            }
            path.move(to: point(0, 0.62))
            path.addCurve(to: point(0.23, 0.03), control1: point(0.06, 0.02), control2: point(0.13, -0.07))
            path.addCurve(to: point(0.48, 0.95), control1: point(0.35, 0.1), control2: point(0.36, 0.9))
            path.addCurve(to: point(0.64, 0.38), control1: point(0.57, 1.07), control2: point(0.61, 0.69))
            path.addCurve(to: point(0.46, 1), control1: point(0.62, 0.85), control2: point(0.56, 1.1))
            path.addCurve(to: point(0.18, 0.06), control1: point(0.31, 0.94), control2: point(0.31, 0.12))
            path.addCurve(to: point(0.01, 0.62), control1: point(0.09, -0.01), control2: point(0.04, 0.34))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - 120Hz ProMotion LazyVStack Lyrics View

struct LyricsView: View {
    var isVisible = true
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("showTranslation") private var showTranslation = true
    @ScaledMetric(relativeTo: .largeTitle) private var lyricSize = MusicTypography.lyricBaseSize
    @ScaledMetric(relativeTo: .largeTitle) private var lineSpacing = MusicTypography.lyricBaseSpacing
    @ScaledMetric(relativeTo: .largeTitle) private var paragraphSpacing = MusicTypography.lyricParagraphSpacing

    @State private var clock = ProMotionPlaybackClock()
    @State private var following = true
    @State private var lastScrollTarget: Int?
    @GestureState private var dragging = false
    @GestureState private var touching = false

    private var shouldRunClock: Bool {
        isVisible && player.isPlaying && scenePhase == .active && !player.lines.isEmpty
    }

    var body: some View {
        let coarseTime = player.lyricPlaybackTime
        let activeIndex = LyricsParser.activeIndex(in: player.lines, at: coarseTime)
        let focused = LyricsParser.activeIndices(in: player.lines, at: coarseTime)

        Group {
            if !isVisible {
                Color.clear
            } else if player.lines.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.white.opacity(0.38))
                    Text("暂无歌词")
                        .font(.title3.bold())
                        .foregroundStyle(.white.opacity(0.85))
                    Text("可从右上角菜单导入 LRC 或 TTML 歌词")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    GeometryReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: paragraphSpacing) {
                                ForEach(player.lines) { line in
                                    let isActive = focused.contains(line.id)
                                    Button {
                                        player.seek(to: line.start)
                                        clock.syncNow(line.start)
                                        following = true
                                        scroll(reader, to: line.id, force: true, seeking: true)
                                        PlayerHaptics.shared.discreteSelection()
                                    } label: {
                                        LyricLineRow(
                                            line: line,
                                            active: isActive,
                                            browsing: touching || dragging || !following,
                                            showTranslation: showTranslation,
                                            size: lyricSize,
                                            lineSpacing: lineSpacing,
                                            reduceMotion: reduceMotion,
                                            clock: clock,
                                            fallbackTime: coarseTime
                                        )
                                    }
                                    .buttonStyle(LyricPressStyle())
                                    .id(line.id)
                                    .accessibilityIdentifier("lyric-\(line.id)")
                                    .accessibilityLabel(line.text.isEmpty ? "间奏" : line.text)
                                    .accessibilityHint("跳到 \(PlaybackTime.label(line.start))")
                                }
                            }
                            .padding(.top, proxy.size.height * 0.24)
                            .padding(.bottom, proxy.size.height * 0.62)
                            .padding(.horizontal, 4)
                        }
                        .scrollIndicators(.hidden)
                        .accessibilityIdentifier("lyrics-scroll")
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .black, location: 0.08),
                                    .init(color: .black, location: 0.86),
                                    .init(color: .clear, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0)
                                .updating($touching) { _, state, _ in state = true }
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 4)
                                .updating($dragging) { _, state, _ in state = true }
                                .onChanged { _ in following = false }
                        )
                        .task(id: touching) {
                            guard !touching, !following else { return }
                            do { try await Task.sleep(for: .seconds(3)) } catch { return }
                            guard !Task.isCancelled, !dragging else { return }
                            following = true
                            scroll(reader, to: LyricsParser.activeIndex(in: player.lines, at: player.lyricPlaybackTime) ?? 0, force: true)
                        }
                        .onChange(of: player.seekRevision) { _, _ in
                            clock.syncNow(player.lyricPlaybackTime)
                            following = true
                            scroll(reader, to: LyricsParser.activeIndex(in: player.lines, at: player.lyricPlaybackTime) ?? 0, force: true, seeking: true)
                        }
                        .onChange(of: activeIndex) { old, index in
                            if following, !dragging, let index {
                                scroll(reader, to: index, seeking: abs(index - (old ?? index)) > 1)
                            }
                        }
                        .onChange(of: player.lines, initial: true) { _, _ in
                            following = true
                            lastScrollTarget = nil
                            scroll(reader, to: activeIndex ?? player.lines.first?.id ?? 0, seeking: true)
                        }
                        .onChange(of: player.current?.id) { _, _ in
                            following = true
                            lastScrollTarget = nil
                            scroll(reader, to: activeIndex ?? player.lines.first?.id ?? 0, seeking: true)
                        }
                        .onChange(of: proxy.size) { _, _ in
                            if following, !dragging { scroll(reader, to: activeIndex ?? 0, force: true, seeking: true) }
                        }
                        .onChange(of: dynamicTypeSize) { _, _ in
                            if following, !dragging { scroll(reader, to: activeIndex ?? 0, force: true, seeking: true) }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if !following {
                                Button {
                                    following = true
                                    scroll(reader, to: activeIndex ?? 0, force: true)
                                } label: {
                                    Label("跟随歌词", systemImage: "location.fill")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(.ultraThinMaterial, in: Capsule())
                                }
                                .padding(.bottom, 6)
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                            }
                        }
                    }
                }
            }
        }
        .onAppear { syncClock() }
        .onDisappear { clock.stop() }
        .onChange(of: shouldRunClock) { _, _ in syncClock() }
        .onChange(of: reduceMotion) { _, _ in syncClock() }
    }

    private func syncClock() {
        let store = player
        clock.configure(active: shouldRunClock, reducedMotion: reduceMotion) { [weak store] in
            store?.livePlaybackTime ?? 0
        }
    }

    private func scroll(_ reader: ScrollViewProxy, to id: Int, force: Bool = false, seeking: Bool = false) {
        guard !dragging, player.lines.contains(where: { $0.id == id }), force || lastScrollTarget != id else { return }
        lastScrollTarget = id
        let animation: Animation? = reduceMotion || seeking ? nil : MusicDesign.lyricSpring
        withAnimation(animation) {
            reader.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.26))
        }
    }
}

private struct LyricPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(configuration.isPressed ? 0.14 : 0))
                    .padding(.horizontal, -10)
                    .padding(.vertical, -8)
            }
    }
}

/// Only active karaoke/countdown rows observe the 120Hz clock — inactive rows
/// NEVER re-evaluate at 120Hz, keeping CPU/GPU headroom wide open on ProMotion.
private struct LyricLineRow: View {
    var line: LyricLine
    var active: Bool
    var browsing: Bool
    var showTranslation: Bool
    var size: CGFloat
    var lineSpacing: CGFloat
    var reduceMotion: Bool
    var clock: ProMotionPlaybackClock
    var fallbackTime: Double

    private var right: Bool { line.agent == "v2" }

    var body: some View {
        VStack(alignment: right ? .trailing : .leading, spacing: 8) {
            if !line.words.isEmpty {
                if active {
                    ActiveKaraokeLine(
                        line: line,
                        clock: clock,
                        size: size,
                        lineSpacing: lineSpacing,
                        right: right,
                        reduceMotion: reduceMotion
                    )
                } else {
                    Text(line.text)
                        .font(MusicTypography.lyric(size: size))
                        .lineSpacing(lineSpacing)
                        .foregroundStyle(.white.opacity(browsing && fallbackTime >= line.start ? 0.72 : 0.34))
                        .multilineTextAlignment(right ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if active {
                    ActiveLyricCountdown(line: line, clock: clock)
                } else {
                    StaticLyricCountdown()
                }
            } else {
                Text(line.text)
                    .font(MusicTypography.lyric(size: size))
                    .lineSpacing(lineSpacing)
                    .foregroundStyle(.white.opacity(active ? 1.0 : (browsing && fallbackTime >= line.start ? 0.72 : 0.34)))
                    .shadow(color: .white.opacity(active ? 0.22 : 0), radius: 10)
                    .multilineTextAlignment(right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showTranslation, let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(active ? 0.82 : 0.34))
                    .multilineTextAlignment(right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let transliteration = line.transliteration, !transliteration.isEmpty {
                Text(transliteration)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(active ? 0.65 : 0.30))
                    .multilineTextAlignment(right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: right ? .trailing : .leading)
        .scaleEffect(active || reduceMotion ? 1.0 : 0.96, anchor: right ? .trailing : .leading)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: active)
    }
}

private struct StaticLyricCountdown: View {
    var body: some View {
        HStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(.white.opacity(0.24)).frame(width: 9, height: 9)
            }
        }
        .frame(height: 30)
        .accessibilityLabel("间奏")
    }
}

private struct ActiveLyricCountdown: View {
    var line: LyricLine
    var clock: ProMotionPlaybackClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let time = clock.time
        let progress = max(0, min(1, (time - line.start) / max(0.1, (line.end ?? line.start + 3) - line.start)))
        HStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { i in
                let threshold = Double(i) / 3.0
                let lit = progress >= threshold
                Circle()
                    .fill(.white.opacity(lit ? 0.95 : 0.25))
                    .frame(width: 9, height: 9)
                    .scaleEffect(reduceMotion ? 1 : (lit ? 1.16 : 0.82))
            }
        }
        .frame(height: 30)
        .accessibilityLabel("间奏")
    }
}

private struct ActiveKaraokeLine: View {
    var line: LyricLine
    var clock: ProMotionPlaybackClock
    var size: CGFloat
    var lineSpacing: CGFloat
    var right: Bool
    var reduceMotion: Bool

    var body: some View {
        let time = clock.time
        LyricFlowLayout(lineSpacing: lineSpacing, right: right) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { index, word in
                let nextStart = index + 1 < line.words.count ? line.words[index + 1].start : line.end
                let end = word.end ?? nextStart
                let progress = highlightProgress(start: word.start, end: end, time: time)
                let lifting = !reduceMotion && progress > 0 && progress < 1

                Text(word.text)
                    .foregroundStyle(.white.opacity(0.36))
                    .lineSpacing(lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: .leading) {
                        Text(word.text)
                            .foregroundStyle(.white)
                            .shadow(color: .white.opacity(lifting ? 0.35 : 0.14), radius: lifting ? 8 : 4)
                            .lineSpacing(lineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .mask(alignment: .leading) {
                                GeometryReader { geometry in
                                    Rectangle().frame(width: geometry.size.width * progress)
                                }
                            }
                    }
                    .offset(y: lifting ? -1.5 : 0)
                    .transaction { $0.animation = nil }
            }
        }
        .font(MusicTypography.lyric(size: size))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
    }

    private func highlightProgress(start: Double, end: Double?, time: Double) -> Double {
        guard time >= start else { return 0 }
        guard let end, end > start else { return 1 }
        return min(1, max(0, (time - start) / (end - start)))
    }
}

private struct LyricFlowLayout: Layout {
    var lineSpacing: CGFloat = 6
    var right = false
    struct Cache {
        var width: CGFloat?
        var spacing: CGFloat = 0
        var right = false
        var result: (CGSize, [CGPoint], [CGSize])?
    }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }
    private func cachedLayout(width: CGFloat, subviews: Subviews, cache: inout Cache) -> (CGSize, [CGPoint], [CGSize]) {
        if cache.width == width, cache.spacing == lineSpacing,
           cache.right == right, let result = cache.result { return result }
        let result = layout(width: width, subviews: subviews)
        cache.width = width; cache.spacing = lineSpacing
        cache.right = right; cache.result = result
        return result
    }
    private func layout(width: CGFloat, subviews: Subviews) -> (CGSize, [CGPoint], [CGSize]) {
        let width = max(1, width)
        let intrinsic = subviews.map { $0.sizeThatFits(.unspecified) }
        var positions: [CGPoint] = [], sizes: [CGSize] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for index in subviews.indices {
            let size = intrinsic[index].width <= width ? intrinsic[index] : subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + lineSpacing; rowHeight = 0 }
            positions.append(CGPoint(x: x, y: y)); sizes.append(size)
            x += size.width; rowHeight = max(rowHeight, size.height)
        }
        if right {
            var start = 0
            while start < positions.count {
                var end = start + 1
                while end < positions.count && positions[end].y == positions[start].y { end += 1 }
                let trailing = positions[end - 1].x + sizes[end - 1].width
                for index in start..<end { positions[index].x += max(0, width - trailing) }
                start = end
            }
        }
        return (CGSize(width: width, height: y + rowHeight), positions, sizes)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        cachedLayout(width: proposal.width ?? 320, subviews: subviews, cache: &cache).0
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let result = cachedLayout(width: bounds.width, subviews: subviews, cache: &cache)
        for i in subviews.indices {
            let point = result.1[i]
            subviews[i].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading, proposal: ProposedViewSize(result.2[i]))
        }
    }
}

// MARK: - Queue View (Apple Music iOS 18 Style)

struct QueueView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @State private var editMode = EditMode.inactive

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    player.toggleShuffle()
                    PlayerHaptics.shared.discreteSelection()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "shuffle")
                        Text("随机播放").font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .foregroundStyle(player.queue.shuffled ? Color.black.opacity(0.85) : .white)
                    .background(
                        player.queue.shuffled ? .white.opacity(0.88) : .white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("随机播放")
                .accessibilityValue(player.queue.shuffled ? "已开启" : "已关闭")

                Button {
                    player.cycleRepeat()
                    PlayerHaptics.shared.discreteSelection()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: player.queue.repeatMode == .one ? "repeat.1" : "repeat")
                        Text(player.queue.repeatMode == .one ? "单曲循环" : player.queue.repeatMode == .all ? "列表循环" : "循环播放")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .foregroundStyle(player.queue.repeatMode != .off ? Color.black.opacity(0.85) : .white)
                    .background(
                        player.queue.repeatMode != .off ? .white.opacity(0.88) : .white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("循环模式")
                .accessibilityValue(player.queue.repeatMode == .off ? "关闭" : player.queue.repeatMode == .all ? "列表循环" : "单曲循环")

                Menu {
                    Button(editMode == .active ? "完成排序" : "调整顺序", systemImage: "arrow.up.arrow.down") {
                        editMode = editMode == .active ? .inactive : .active
                    }
                    Button("清空待播歌曲", role: .destructive) { player.clearUpcoming() }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 40, height: 36)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            HStack(alignment: .firstTextBaseline) {
                Text("待播清单").font(.system(size: 17, weight: .bold))
                Spacer()
                Text("\(player.queue.upcoming.count) 首待播")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }

            List {
                if !player.queue.nextInQueue.isEmpty {
                    Section {
                        entries(player.queue.nextInQueue, start: player.queue.index + 1)
                    } header: {
                        HStack {
                            Text("接下来播放").foregroundStyle(.white.opacity(0.65))
                            Spacer()
                            Button("清空", action: player.clearNextInQueue)
                                .textCase(nil)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                Section {
                    entries(player.queue.upNext, start: player.queue.index + 1 + player.queue.nextInQueue.count)
                } header: {
                    Text("随后播放").foregroundStyle(.white.opacity(0.65))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, $editMode)
            .scrollIndicators(.hidden)
        }
    }

    private func entries(_ entries: [QueueEntry], start: Int) -> some View {
        ForEach(entries) { entry in
            if let track = library.track(entry.trackID) {
                queueRow(track) { player.selectQueueEntry(entry.id) }
                    .contextMenu {
                        if entry.requested != true {
                            Button("移至下一首", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                player.moveQueueEntryNext(entry.id)
                            }
                        }
                        Button("移除", role: .destructive) { player.removeQueueEntry(entry.id) }
                    }
                    .swipeActions(edge: .leading) {
                        if entry.requested != true {
                            Button("下一首") { player.moveQueueEntryNext(entry.id) }
                                .tint(MusicDesign.accent)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
        }
        .onDelete { offsets in
            let ids = offsets.map { entries[$0].id }
            for id in ids { player.removeQueueEntry(id) }
        }
        .onMove { offsets, destination in
            player.moveQueueEntries(from: IndexSet(offsets.map { $0 + start }), to: destination + start)
        }
    }

    private func queueRow(_ track: Track, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ArtworkView(track: track, radius: 6, tier: .thumbnail, showBorder: false)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct TrackInformationView: View {
    var track: Track?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                if let track {
                    Section("标签") {
                        LabeledContent("标题", value: track.title)
                        LabeledContent("艺人", value: track.artist)
                        LabeledContent("专辑", value: track.album)
                    }
                    Section("音频") {
                        LabeledContent("文件", value: track.originalFilename ?? track.filename)
                        LabeledContent("解码", value: track.decodedFilename == nil ? "系统" : "FFmpeg → PCM")
                        LabeledContent("编码", value: track.codec ?? (track.filename as NSString).pathExtension.uppercased())
                        if let rate = track.sampleRate { LabeledContent("采样率", value: "\(String(format: "%.1f", rate / 1000)) kHz") }
                        if let bits = track.bitsPerSample, bits > 0 { LabeledContent("位深", value: "\(bits) bit") }
                        if let bitrate = track.bitRate, bitrate > 0 { LabeledContent("码率", value: "\(bitrate / 1000) kbps") }
                        LabeledContent("时长", value: PlaybackTime.label(track.duration))
                    }
                }
            }
            .navigationTitle("音频信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
