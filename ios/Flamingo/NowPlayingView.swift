import FlamingoCore
import SwiftUI
import UniformTypeIdentifiers

private enum PlayerPanel { case artwork, lyrics, queue }

struct NowPlayingView: View {
    var presentation: PlayerPresentation
    var safeArea: EdgeInsets
    var transitionTravel: CGFloat
    var hideArtwork: Bool
    var artworkFrame: (CGRect?) -> Void
    var close: () -> Void
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var panel = PlayerPanel.artwork
    @State private var importingLyrics = false
    @State private var lyricsTarget: UUID?
    @State private var sleepSheet = false
    @State private var information = false

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                FlowingArtworkBackground(track: player.current, active: player.isPlaying && presentation.phase == .expanded)
                Group {
                    if landscape {
                        VStack(spacing: 0) {
                            header
                            HStack(spacing: 36) {
                                primaryContent.frame(maxWidth: .infinity, maxHeight: .infinity)
                                VStack(spacing: 20) { metadata; PlaybackProgressView(); transport; volume; footer }
                                    .frame(maxWidth: 380)
                            }.padding(.horizontal, 32).padding(.bottom, 20)
                        }.padding(.top, safeArea.top).padding(.bottom, safeArea.bottom)
                    } else if dynamicTypeSize.isAccessibilitySize {
                        ScrollView {
                            VStack(spacing: 24) {
                                header
                                metadata
                                primaryContent.frame(height: proxy.size.height * 0.44)
                                PlaybackProgressView()
                                transport
                                volume
                                footer
                            }.padding(.horizontal, 24).padding(.top, safeArea.top).padding(.bottom, safeArea.bottom + 20)
                        }
                    } else {
                        portraitContent(size: proxy.size)
                    }
                }.frame(maxWidth: 1000).frame(maxWidth: .infinity)
                    .accessibilityHidden(!presentation.isPresented)
            }.coordinateSpace(name: "player-content")
                .animation(reduceMotion ? nil : PlayerMotion.panel, value: panel)
                .foregroundStyle(.white).environment(\.colorScheme, .dark)
        }.accessibilityElement(children: .contain)
            .fileImporter(isPresented: $importingLyrics,
                          allowedContentTypes: [UTType(filenameExtension: "lrc") ?? .plainText, UTType(filenameExtension: "ttml") ?? .xml, .xml, .plainText]) { result in
                switch result {
                case .success(let url):
                    if let id = lyricsTarget { Task { await library.importLyrics(url, for: id); player.refreshLyrics() } }
                case .failure(let error): library.errorMessage = error.localizedDescription
                }
            }
            .sheet(isPresented: $sleepSheet) { NavigationStack { SleepTimerView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sleepSheet = false } } } } }
            .sheet(isPresented: $information) { TrackInformationView(track: player.current) }
            .accessibilityAction(.escape, close)
    }
    // Full-screen proportions measured from the supplied 1280 × 2774 reference.
    private func portraitContent(size: CGSize) -> some View {
        let width = size.width * 0.85
        let metadataHeight = size.width * 0.167
        let contentTop = size.height * (panel == .artwork ? 0.11 : 0.19)
        let contentBottom = size.height * (panel == .artwork ? 0.51 : panel == .lyrics ? 0.575 : 0.63)
        return ZStack(alignment: .topLeading) {
            header.frame(width: size.width, height: 44)
                .position(x: size.width / 2, y: max(safeArea.top + 10, size.height * 0.073))
            primaryContent.frame(width: width, height: max(1, contentBottom - contentTop))
                .position(x: size.width / 2, y: (contentTop + contentBottom) / 2)
            metadata.frame(width: width, height: metadataHeight)
                .position(x: size.width / 2, y: size.height * (panel == .artwork ? 0.56 : 0.1375))
            PlaybackProgressView().frame(width: width, height: 64)
                .position(x: size.width / 2, y: size.height * 0.662 + 7)
            transport.frame(width: width * 0.875, height: 72)
                .position(x: size.width / 2, y: size.height * 0.769)
            volume.frame(width: width, height: 44)
                .position(x: size.width / 2, y: size.height * 0.874)
            footer.frame(width: size.width * 0.8, height: 44)
                .position(x: size.width / 2, y: min(size.height * 0.931, size.height - safeArea.bottom - 22))
        }.frame(width: size.width, height: size.height)
    }

    private var header: some View {
        Button(action: close) {
            Capsule().fill(.white.opacity(0.35)).frame(width: 62, height: 4)
                .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("收起播放器").accessibilityIdentifier("close-player")
            .accessibilityValue(String(describing: presentation.phase))
            .highPriorityGesture(dismissGesture)
    }
    @GestureState private var coverX: CGFloat = 0
    private var coverGesture: some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .named("player-root"))
            .updating($coverX) { value, x, _ in
                let d = value.translation
                guard !reduceMotion, presentation.phase == .expanded,
                      abs(d.width) > abs(d.height) * 1.25 else { return }
                x = min(76, max(-76, d.width * 0.46))
            }
            .onChanged { value in
                let d = value.translation
                if presentation.phase == .dragging || (coverX == 0 && d.height > abs(d.width) * 1.25) {
                    presentation.drag(translation: d.height, travel: transitionTravel)
                }
            }
            .onEnded { value in
                if presentation.phase == .dragging {
                    presentation.endDrag(predictedTranslation: value.predictedEndTranslation.height,
                        travel: transitionTravel, reduceMotion: reduceMotion, velocity: value.velocity.height)
                    return
                }
                let d = value.translation
                guard presentation.phase == .expanded, abs(d.width) > max(28, abs(d.height) * 1.25),
                      max(abs(d.width), abs(value.predictedEndTranslation.width)) > 85 else { return }
                let changed = d.width < 0 ? (player.canGoNext && player.next()) : (player.canGoPrevious && player.previous())
                if changed { PlayerHaptics.shared.discreteSelection() }
            }
    }
    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("player-root"))
            .onChanged { value in
                guard presentation.phase == .dragging || abs(value.translation.height) > abs(value.translation.width) else { return }
                presentation.drag(translation: value.translation.height, travel: transitionTravel)
            }
            .onEnded { value in
                presentation.endDrag(predictedTranslation: value.predictedEndTranslation.height,
                                     travel: transitionTravel, reduceMotion: reduceMotion, velocity: value.velocity.height)
            }
    }
    @ViewBuilder private var primaryContent: some View {
        switch panel {
        case .artwork:
            GeometryReader { geometry in
                let side = max(1, min(geometry.size.width, geometry.size.height))
                ArtworkView(track: player.current, radius: 16)
                    .frame(width: side, height: side)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player-content")) } action: { artworkFrame($0) }
                    .scaleEffect(reduceMotion || player.isPlaying ? 1 : 0.94)
                    .animation(reduceMotion ? nil : PlayerMotion.artwork, value: player.isPlaying)
                    .opacity(hideArtwork ? 0 : 1)
                    .animation(nil, value: hideArtwork)
                    .onDisappear { artworkFrame(nil) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .offset(x: coverX)
                    .animation(reduceMotion || coverX != 0 ? nil : PlayerMotion.artwork, value: coverX)
                    .contentShape(Rectangle()).gesture(coverGesture)
            }
        case .lyrics:
            LyricsView(isVisible: presentation.isPresented).transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.98)))
        case .queue:
            QueueView().transition(.opacity)
        }
    }
    private var metadata: some View {
        HStack(spacing: 12) {
            if panel != .artwork {
                ArtworkView(track: player.current, radius: 10)
                    .frame(width: UIScreen.main.bounds.width * 0.167, height: UIScreen.main.bounds.width * 0.167)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "").font(panel == .artwork ? MusicTypography.title : .system(size: 19, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Menu {
                    if let track = player.current {
                        ForEach(library.artists(for: track), id: \.self) { name in Button(name) { library.navigationTarget = .artist(name) } }
                    }
                } label: { Text(player.current?.artist ?? "").font(panel == .artwork ? MusicTypography.body : .system(size: 18)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: player.current?.id)
            Button { if let track = player.current { library.toggleFavorite(track.id); PlayerHaptics.shared.discreteSelection() } } label: {
                Image(systemName: player.current?.isFavorite == true ? "star.fill" : "star")
                    .font(.system(size: 23, weight: .regular)).frame(width: 36, height: 44)
            }.buttonStyle(PressStyle()).accessibilityLabel(player.current?.isFavorite == true ? "取消收藏" : "收藏")
            Menu {
                if let track = player.current { TrackActions(track: track) }
                Button("导入歌词", systemImage: "text.bubble") { lyricsTarget = player.current?.id; importingLyrics = true }
                Button("睡眠定时", systemImage: "moon.zzz") { sleepSheet = true }
                Button("音频信息", systemImage: "info.circle") { information = true }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 22, weight: .bold)).frame(width: 36, height: 44)
            }.accessibilityLabel("更多播放选项")
        }.contentShape(Rectangle()).simultaneousGesture(dismissGesture)
    }
    private var transport: some View {
        HStack(spacing: 0) {
            Button { if player.previous() { PlayerHaptics.shared.discreteSelection() } } label: { Image(systemName: "backward.fill").font(.system(size: 30)).frame(maxWidth: .infinity).frame(height: 64) }.accessibilityLabel("上一首").disabled(!player.canGoPrevious)
            Button(action: player.toggle) { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 42)).frame(maxWidth: .infinity).frame(height: 64).contentTransition(reduceMotion ? .identity : .symbolEffect(.replace)) }
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放").accessibilityIdentifier("player-play-pause")
            Button { if player.next() { PlayerHaptics.shared.discreteSelection() } } label: { Image(systemName: "forward.fill").font(.system(size: 30)).frame(maxWidth: .infinity).frame(height: 64) }.accessibilityLabel("下一首").disabled(!player.canGoNext)
        }.frame(maxWidth: .infinity).foregroundStyle(.white).buttonStyle(PressStyle())
    }
    private var volume: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.fill").font(MusicTypography.caption)
            AdaptiveSystemVolumeSlider(enabled: presentation.phase == .expanded && scenePhase == .active, trackID: player.current?.id).frame(height: 44)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 15))
        }.foregroundStyle(.white.opacity(0.5)).frame(height: 44)
    }
    private var footer: some View {
        HStack(spacing: 0) {
            Button { panel = panel == .lyrics ? .artwork : .lyrics } label: {
                Image(systemName: panel == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(panel == .lyrics ? Color.black.opacity(0.65) : Color.white.opacity(0.65))
                    .frame(width: 39, height: 39)
                    .background {
                        if panel == .lyrics {
                            Circle().fill(.white.opacity(0.72))
                                .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 0.8))
                        }
                    }
                    .frame(width: 44, height: 44)
            }.frame(maxWidth: .infinity)
                .accessibilityLabel("歌词").accessibilityIdentifier("show-lyrics")
            ZStack {
                Image(systemName: "airplayaudio").font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.white.opacity(0.65))
                    .allowsHitTesting(false).accessibilityHidden(true)
                AirPlayButton(white: true, hidesGlyph: true).frame(width: 44, height: 44)
            }.frame(maxWidth: .infinity)
            Button { panel = panel == .queue ? .artwork : .queue } label: {
                Image(systemName: "list.bullet").font(.system(size: 23, weight: .regular))
                    .foregroundStyle(panel == .queue ? Color.black.opacity(0.65) : Color.white.opacity(0.65))
                    .frame(width: 39, height: 39)
                    .background {
                        if panel == .queue {
                            Circle().fill(.white.opacity(0.72))
                                .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 0.8))
                        }
                    }
                    .frame(width: 44, height: 44)
            }.frame(maxWidth: .infinity)
                .accessibilityLabel("待播清单").accessibilityIdentifier("show-queue")
        }.buttonStyle(PressStyle())
    }
}

private struct PlaybackProgressView: View {
    @Environment(PlayerStore.self) private var player
    @State private var scrubbing: Double?
    @Environment(PlayerPresentation.self) private var presentation
    @Environment(\.scenePhase) private var scenePhase
    private var currentTime: Double { scrubbing ?? player.elapsed }
    var body: some View {
        VStack(spacing: -6) {
            AdaptiveProgressSlider(value: currentTime, total: player.duration, trackID: player.current?.id,
                                   enabled: presentation.phase == .expanded && scenePhase == .active,
                                   preview: { scrubbing = $0 },
                                   commit: { player.seek(to: $0); scrubbing = nil },
                                   cancelled: { scrubbing = nil })
                .frame(height: 44)
            HStack {
                Text(PlaybackTime.label(currentTime))
                Spacer()
                Text("−" + PlaybackTime.label(max(0, player.duration - currentTime)))
            }.frame(height: 20).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .overlay {
                    if player.current?.isLossless == true {
                        HStack(spacing: 4) {
                            LosslessMark().frame(width: 20, height: 13)
                            Text("Lossless").font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Lossless audio")
                    }
                }
                .foregroundStyle(.white.opacity(0.5))
        }.onChange(of: player.current?.id) { _, _ in scrubbing = nil }
            .onChange(of: player.duration) { _, duration in if !duration.isFinite || duration <= 0 { scrubbing = nil } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { scrubbing = nil } }
            .onChange(of: presentation.phase) { _, phase in if phase != .expanded { scrubbing = nil } }
            .onDisappear { scrubbing = nil }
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

struct LyricsView: View {
    var isVisible = true
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("showTranslation") private var showTranslation = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var lyricSize = MusicTypography.lyricBaseSize
    @ScaledMetric(relativeTo: .largeTitle) private var lineSpacing = MusicTypography.lyricBaseSpacing
    @ScaledMetric(relativeTo: .largeTitle) private var paragraphSpacing = MusicTypography.lyricParagraphSpacing
    @State private var following = true
    @State private var lastScrollTarget: Int?
    @GestureState private var dragging = false
    @GestureState private var touching = false
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        // Line selection follows the engine's periodic updates. Only the
        // active word masks need a display-cadence media clock.
        content(at: player.lyricPlaybackTime)
    }

    private func content(at time: Double) -> some View {
        let activeIndex = LyricsParser.activeIndex(in: player.lines, at: time)
        let focused = LyricsParser.activeIndices(in: player.lines, at: time)
        return Group {
            if !isVisible {
                Color.clear
            } else if player.lines.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "quote.bubble").font(.largeTitle).foregroundStyle(.white.opacity(0.4))
                    Text("暂无歌词").font(MusicTypography.title)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    GeometryReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: paragraphSpacing) {
                                ForEach(player.lines) { line in
                                    let active = focused.contains(line.id)
                                    Button {
                                        player.seek(to: line.start); following = true
                                        scroll(reader, to: line.id, force: true, seeking: true)
                                    } label: {
                                        LyricRowContent(line: line, active: active, time: time,
                                                        browsing: touching || dragging || !following,
                                                        showTranslation: showTranslation, size: lyricSize,
                                                        lineSpacing: lineSpacing, reduceMotion: reduceMotion)
                                    }.buttonStyle(LyricPressStyle()).id(line.id)
                                        .blur(radius: restingBlur(for: line, active: active, focus: activeIndex))
                                        .animation(reduceMotion ? nil : .easeInOut(duration: touching || dragging ? 0.14 : 0.38), value: restingBlur(for: line, active: active, focus: activeIndex))
                                        .accessibilityIdentifier("lyric-\(line.id)")
                                        .accessibilityLabel(line.text.isEmpty ? "间奏" : line.text)
                                        .accessibilityHint("跳到 \(PlaybackTime.label(line.start))")
                                }
                            }.padding(.top, proxy.size.height * 0.3).padding(.bottom, proxy.size.height * 0.65).padding(.horizontal, 4)
                        }.scrollIndicators(.hidden).accessibilityIdentifier("lyrics-scroll")
                            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                            .simultaneousGesture(DragGesture(minimumDistance: 0)
                                .updating($touching) { _, state, _ in state = true })
                            .simultaneousGesture(DragGesture(minimumDistance: 3)
                                .updating($dragging) { _, state, _ in state = true }
                                .onChanged { _ in following = false })
                            .task(id: touching) {
                                guard !touching, !following else { return }
                                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                                guard !Task.isCancelled, !dragging else { return }
                                following = true
                                scroll(reader, to: LyricsParser.activeIndex(in: player.lines, at: player.lyricPlaybackTime) ?? 0, force: true)
                            }
                            .onChange(of: player.seekRevision) { _, _ in
                                following = true
                                scroll(reader, to: activeIndex ?? 0, force: true, seeking: true)
                            }
                            .onChange(of: activeIndex) { old, index in
                                if following, !dragging, let index {
                                    scroll(reader, to: index, seeking: abs(index - (old ?? index)) > 1)
                                }
                            }
                            .onChange(of: player.lines, initial: true) { _, _ in
                                following = true; lastScrollTarget = nil
                                scroll(reader, to: activeIndex ?? player.lines.first?.id ?? 0, seeking: true)
                            }
                            .onChange(of: player.current?.id) { _, _ in
                                following = true; lastScrollTarget = nil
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
                                    Button { following = true; scroll(reader, to: activeIndex ?? 0, force: true) } label: { Label("跟随歌词", systemImage: "location.fill").font(.caption.bold()).padding(.horizontal, 16).frame(minHeight: 44).modifier(DockGlassStyle(interactive: true)).environment(\.colorScheme, .dark) }.padding(.bottom, 5)
                                }
                            }
                    }
                }
            }
        }
    }
    private func restingBlur(for line: LyricLine, active: Bool, focus: Int?) -> CGFloat {
        guard isVisible, scenePhase == .active, !reduceMotion, following, !touching, !dragging, !active else { return 0 }
        // Blur both sides by visual line distance, independent of long musical gaps.
        let distance = abs(line.id - (focus ?? 0))
        return min(2.8, 0.6 + CGFloat(distance) * 0.65)
    }

    private func scroll(_ reader: ScrollViewProxy, to id: Int, force: Bool = false, seeking: Bool = false) {
        guard !dragging, player.lines.contains(where: { $0.id == id }), force || lastScrollTarget != id else { return }
        lastScrollTarget = id
        let animation: Animation? = reduceMotion || seeking ? nil : MusicDesign.lyricSpring
        withAnimation(animation) { reader.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.32)) }
    }
}

private struct LyricPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(configuration.isPressed ? 0.12 : 0))
                    .padding(.horizontal, -10).padding(.vertical, -8)
            }
    }
}

private struct LyricRowContent: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    var line: LyricLine
    var active: Bool
    var time: Double
    var browsing: Bool
    var showTranslation: Bool
    var size: CGFloat
    var lineSpacing: CGFloat
    var reduceMotion: Bool
    private var right: Bool { line.agent == "v2" }

    var body: some View {
        VStack(alignment: right ? .trailing : .leading, spacing: 8) {
            if !line.words.isEmpty {
                if active && player.isPlaying && !reduceMotion && scenePhase == .active {
                    TimelineView(.animation) { _ in
                        KaraokeLine(line: line, active: true, time: player.lyricPlaybackTime, browsing: browsing,
                                    size: size, lineSpacing: lineSpacing, right: right)
                    }
                } else {
                    KaraokeLine(line: line, active: active, time: time, browsing: browsing,
                                size: size, lineSpacing: lineSpacing, right: right)
                }
            } else if line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                LyricCountdown(line: line, time: time, active: active)
            } else {
                Text(line.text).font(MusicTypography.lyric(size: size))
                    .lineSpacing(lineSpacing)
                    .foregroundStyle(.white.opacity(active || browsing && time >= line.start ? 1 : 0.42))
                    .multilineTextAlignment(right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showTranslation, let translation = line.translation, !translation.isEmpty {
                Text(translation).font(MusicTypography.subheadline)
                    .foregroundStyle(.white.opacity(active ? 0.8 : 0.4))
                    .multilineTextAlignment(right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let transliteration = line.transliteration, !transliteration.isEmpty {
                Text(transliteration).font(MusicTypography.subheadline)
                    .foregroundStyle(.white.opacity(active ? 0.65 : 0.35))
                    .multilineTextAlignment(right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: right ? .trailing : .leading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: active)
    }
}

private struct LyricCountdown: View {
    var line: LyricLine
    var time: Double
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let progress = max(0, min(1, (time - line.start) / max(0.1, (line.end ?? line.start + 3) - line.start)))
        HStack(spacing: 8) {
            ForEach(0..<3) { i in
                Circle().fill(.white.opacity(active && progress >= Double(i) / 3 ? 1 : 0.25))
                    .frame(width: 9, height: 9).scaleEffect(reduceMotion ? 1 : (active && progress >= Double(i) / 3 ? 1.12 : 0.8))
            }
        }.frame(height: 30).animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: progress).accessibilityLabel("间奏")
    }
}

private struct KaraokeLine: View {
    var line: LyricLine
    var active: Bool
    var time: Double
    var browsing: Bool
    var size: CGFloat
    var lineSpacing: CGFloat
    var right: Bool
    var body: some View {
        LyricFlowLayout(lineSpacing: lineSpacing, right: right) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { index, word in
                let nextStart = index + 1 < line.words.count ? line.words[index + 1].start : line.end
                let end = word.end ?? nextStart
                let progress = highlightProgress(start: word.start, end: end, time: time)
                Text(word.text).foregroundStyle(.white.opacity(active ? 0.4 : 0.42))
                    .lineSpacing(lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: .leading) {
                        Text(word.text).foregroundStyle(.white).lineSpacing(lineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .mask(alignment: .leading) {
                                GeometryReader { geometry in Rectangle().frame(width: geometry.size.width * progress) }
                            }
                    }
                    .transaction { $0.animation = nil }
            }
        }
        .font(MusicTypography.lyric(size: size))
        .accessibilityElement(children: .ignore).accessibilityLabel(line.text)
    }

    private func highlightProgress(start: Double, end: Double?, time: Double) -> Double {
        guard active || browsing, time >= start else { return 0 }
        // An untimed word end is not a license to invent a karaoke duration.
        guard let end, end > start else { return 1 }
        return min(1, max(0, (time - start) / (end - start)))
    }
}

private struct LyricFlowLayout: Layout {
    var lineSpacing: CGFloat = 5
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

struct QueueView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @State private var editMode = EditMode.inactive
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) { Text("待播清单").font(MusicTypography.title); Text("\(player.queue.upcoming.count) 首待播歌曲").font(MusicTypography.subheadline).foregroundStyle(.white.opacity(0.5)) }
                Spacer()
                Menu {
                    Button(editMode == .active ? "完成排序" : "调整顺序", systemImage: "arrow.up.arrow.down") { editMode = editMode == .active ? .inactive : .active }
                    Button("清空待播歌曲", role: .destructive) { player.clearUpcoming() }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 36) }
                Button { player.toggleShuffle(); PlayerHaptics.shared.discreteSelection() } label: {
                    Image(systemName: "shuffle").frame(width: 40, height: 36)
                        .background(player.queue.shuffled ? .white.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.accessibilityLabel("随机播放").accessibilityValue(player.queue.shuffled ? "已开启" : "已关闭")
                Button { player.cycleRepeat(); PlayerHaptics.shared.discreteSelection() } label: {
                    Image(systemName: player.queue.repeatMode == .one ? "repeat.1" : "repeat").frame(width: 40, height: 36)
                        .background(player.queue.repeatMode != .off ? .white.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.accessibilityLabel("循环模式").accessibilityValue(player.queue.repeatMode == .off ? "关闭" : player.queue.repeatMode == .all ? "列表循环" : "单曲循环")
            }
            List {
                    if let current = player.current {
                        queueRow(current, current: true) {}.padding(.bottom, 16).listRowBackground(Color.clear)
                    }
                    if !player.queue.nextInQueue.isEmpty {
                        Section {
                            entries(player.queue.nextInQueue, start: player.queue.index + 1)
                        } header: {
                            HStack { Text("接下来播放"); Spacer(); Button("清空", action: player.clearNextInQueue).textCase(nil) }
                        }
                    }
                    Section("随后播放") {
                        entries(player.queue.upNext, start: player.queue.index + 1 + player.queue.nextInQueue.count)
                    }
            }.listStyle(.plain).scrollContentBackground(.hidden).environment(\.editMode, $editMode)
                .scrollIndicators(.hidden)
        }
    }
    private func entries(_ entries: [QueueEntry], start: Int) -> some View {
        ForEach(entries) { entry in
            if let track = library.track(entry.trackID) {
                queueRow(track, current: false) { player.selectQueueEntry(entry.id) }
                    .contextMenu {
                        if entry.requested != true { Button("移至下一首", systemImage: "text.line.first.and.arrowtriangle.forward") { player.moveQueueEntryNext(entry.id) } }
                        Button("移除", role: .destructive) { player.removeQueueEntry(entry.id) }
                    }
                    .swipeActions(edge: .leading) {
                        if entry.requested != true { Button("下一首") { player.moveQueueEntryNext(entry.id) }.tint(MusicDesign.accent) }
                    }.listRowBackground(Color.clear)
            }
        }.onDelete { offsets in
            let ids = offsets.map { entries[$0].id }; for id in ids { player.removeQueueEntry(id) }
        }.onMove { offsets, destination in
            player.moveQueueEntries(from: IndexSet(offsets.map { $0 + start }), to: destination + start)
        }
    }
    private func queueRow(_ track: Track, current: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ArtworkView(track: track, pixels: 160, radius: 5).frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(MusicTypography.headline).lineLimit(1)
                    Text(current ? "正在播放 · \(track.artist)" : track.artist).font(MusicTypography.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if current { Image(systemName: "waveform").foregroundStyle(.white.opacity(0.7)) }
            }.padding(.vertical, 7).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(current)
    }
}

private struct TrackInformationView: View {
    var track: Track?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                if let track {
                    Section("标签") { LabeledContent("标题", value: track.title); LabeledContent("艺人", value: track.artist); LabeledContent("专辑", value: track.album) }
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
            }.navigationTitle("音频信息").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
