import AVKit
import FlamingoCore
import MediaPlayer
import SwiftUI

enum MusicDesign {
    // Official iOS 18 Apple Music signature pink-red tint (#FA233B).
    static let accent = Color(red: 0.98, green: 0.14, blue: 0.23)
    static let spring = Animation.spring(response: 0.44, dampingFraction: 0.86)
    static let lyricSpring = Animation.spring(response: 0.50, dampingFraction: 0.88)
    static let pageInset: CGFloat = 20
}

enum MusicTypography {
    static let largeTitle = Font.largeTitle.bold()
    static let title = Font.title2.bold()
    static let headline = Font.headline
    static let body = Font.body
    static let subheadline = Font.subheadline
    static let caption = Font.caption
    static let compactHeadline = Font.subheadline.weight(.semibold)
    static let tabLabel = Font.caption2.weight(.medium)
    static let lyricBaseSize: CGFloat = 31
    static let lyricBaseSpacing: CGFloat = 6
    static let lyricParagraphSpacing: CGFloat = 26

    static func lyric(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .default)
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? PlayerMotion.reduced : PlayerMotion.control, value: configuration.isPressed)
    }
}

/// Classic iOS 18 Apple Music transport press: crisp spring scale with soft circular halo.
struct TransportPressStyle: ButtonStyle {
    var haloSize: CGFloat = 56
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(.white.opacity(configuration.isPressed ? 0.16 : 0))
                    .frame(width: haloSize, height: haloSize)
                    .scaleEffect(configuration.isPressed ? 1.0 : 0.72)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.86 : 1.0)
            .animation(reduceMotion ? PlayerMotion.reduced : .spring(response: 0.24, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

/// Async multi-tier artwork renderer. Never performs disk I/O inside SwiftUI body.
struct ArtworkView: View {
    var track: Track?
    var radius: CGFloat = 8
    var tier: ArtworkTier = .card
    var showBorder: Bool = true
    var square: Bool = true

    @State private var loadedImage: UIImage?
    @State private var loadedFilename: String?

    private var displayedImage: UIImage? {
        let filename = track?.artworkFilename
        if loadedFilename == filename, let loadedImage {
            return loadedImage
        }
        return ArtworkCache.shared.cachedImage(filename, tier: tier)
    }

    var body: some View {
        GeometryReader { proxy in
            let image = displayedImage
            ZStack {
                Color(uiColor: .secondarySystemFill)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: max(16, proxy.size.width * 0.28), weight: .medium))
                        .foregroundStyle(MusicDesign.accent.opacity(0.65))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                if showBorder && radius > 0 {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                }
            }
        }
        .modifier(SquareAspectModifier(enabled: square))
        .accessibilityHidden(true)
        .task(id: track?.artworkFilename) {
            let filename = track?.artworkFilename
            guard let filename, !filename.isEmpty else {
                loadedImage = nil
                loadedFilename = nil
                return
            }
            if let hit = ArtworkCache.shared.cachedImage(filename, tier: tier) {
                loadedImage = hit
                loadedFilename = filename
                return
            }
            let image = await ArtworkCache.shared.loadImage(filename, tier: tier)
            guard !Task.isCancelled else { return }
            loadedImage = image
            loadedFilename = filename
        }
    }
}

private struct SquareAspectModifier: ViewModifier {
    var enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.aspectRatio(1, contentMode: .fit)
        } else {
            content
        }
    }
}

/// Lightweight GPU-friendly card footer tint derived from cached artwork palette
/// (replaces the old real-time blur(radius: 30) on every Home shelf card).
struct ArtworkTint: View {
    var track: Track?
    @State private var palette: ArtworkColorPalette = .fallback

    var body: some View {
        let colors = palette.swiftUIColors
        LinearGradient(
            colors: [
                colors[2].opacity(0.95),
                colors[1].opacity(0.98)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(Color.black.opacity(0.18))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: track?.artworkFilename) {
            let filename = track?.artworkFilename
            if let cached = ArtworkCache.shared.cachedPalette(filename) {
                palette = cached
            } else {
                palette = await ArtworkCache.shared.loadPalette(filename)
            }
        }
    }
}

/// Smooth iOS 18 Apple Music marquee text with feathered edge fade when overflowing.
struct MarqueeText: View {
    var text: String
    var font: Font
    var color: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var animating = false

    private let gap: CGFloat = 44
    private var overflows: Bool { textWidth > containerWidth + 2 && containerWidth > 10 }

    var body: some View {
        GeometryReader { proxy in
            let avail = proxy.size.width
            ZStack(alignment: .leading) {
                // Hidden probe to measure intrinsic single-line width.
                Text(text)
                    .font(font)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }

                if overflows && !reduceMotion {
                    HStack(spacing: gap) {
                        Text(text).font(font).foregroundStyle(color).fixedSize(horizontal: true, vertical: false)
                        Text(text).font(font).foregroundStyle(color).fixedSize(horizontal: true, vertical: false)
                    }
                    .offset(x: offset)
                } else {
                    Text(text)
                        .font(font)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: avail, alignment: .leading)
            .clipped()
            .mask {
                if overflows && !reduceMotion {
                    LinearGradient(
                        stops: [
                            .init(color: animating ? .clear : .black, location: 0),
                            .init(color: .black, location: 0.05),
                            .init(color: .black, location: 0.90),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                } else {
                    Color.black
                }
            }
            .onAppear { containerWidth = avail }
            .onChange(of: avail) { _, newValue in containerWidth = newValue }
        }
        .frame(height: 28)
        .task(id: "\(text)-\(Int(textWidth))-\(Int(containerWidth))") {
            offset = 0
            animating = false
            guard overflows, !reduceMotion else { return }
            let cycleDistance = textWidth + gap
            let duration = max(4.0, Double(cycleDistance) / 30.0)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.4))
                guard !Task.isCancelled else { break }
                animating = true
                withAnimation(.linear(duration: duration)) {
                    offset = -cycleDistance
                }
                try? await Task.sleep(for: .seconds(duration + 0.15))
                guard !Task.isCancelled else { break }
                offset = 0
                animating = false
            }
        }
    }
}

struct AirPlayButton: UIViewRepresentable {
    var white = false
    var hidesGlyph = false
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.accessibilityLabel = "音频输出与 AirPlay"
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = hidesGlyph ? .clear : white ? .white.withAlphaComponent(0.78) : .label
        view.activeTintColor = hidesGlyph ? .clear : UIColor(MusicDesign.accent)
    }
}

struct MusicEmptyState: View {
    var title: String
    var message: String
    var symbol: String = "music.note"
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            if !message.isEmpty { Text(message) }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(MusicDesign.accent)
            }
        }
    }
}

struct TrackRow: View {
    let track: Track
    var subtitle: String? = nil
    var showArtwork = true
    var number: Int? = nil
    var showMenu = true
    var action: () -> Void
    @Environment(PlayerStore.self) private var player

    private var isCurrent: Bool { player.current?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    if showArtwork {
                        ZStack {
                            ArtworkView(track: track, radius: 6, tier: .thumbnail)
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(.black.opacity(0.32))
                                Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            }
                        }
                        .frame(width: 48, height: 48)
                    } else if let number {
                        if isCurrent {
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MusicDesign.accent)
                                .frame(width: 24)
                        } else {
                            Text("\(number)")
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(isCurrent ? MusicDesign.accent : .primary)
                            .lineLimit(1)
                        if showArtwork || subtitle != nil {
                            Text(subtitle ?? track.artist)
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if track.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MusicDesign.accent)
                    }
                }
                .frame(minHeight: showArtwork ? 54 : 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.title)，\(track.artist)")
            .accessibilityValue(isCurrent ? "当前歌曲" : "")

            if showMenu {
                Menu {
                    TrackActions(track: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多选项")
            }
        }
    }
}

struct TrackActions: View {
    let track: Track
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    var body: some View {
        Button(track.isFavorite ? "取消收藏" : "收藏", systemImage: track.isFavorite ? "star.slash" : "star") { library.toggleFavorite(track.id) }
        Button("接下来播放", systemImage: "text.line.first.and.arrowtriangle.forward") { player.enqueue(track.id, next: true) }
        Button("最后播放", systemImage: "text.line.last.and.arrowtriangle.forward") { player.enqueue(track.id, next: false) }
        Button("添加到歌单", systemImage: "text.badge.plus") { library.playlistAddition = PlaylistAddition(trackIDs: [track.id]) }
        Menu("前往艺人", systemImage: "music.mic") {
            ForEach(library.artists(for: track), id: \.self) { name in Button(name) { library.navigationTarget = .artist(name) } }
        }
        Button("前往专辑", systemImage: "square.stack") { library.navigationTarget = .album(track.albumKey) }
        ShareLink(item: LibraryPaths.audio.appending(path: track.filename)) { Label("分享音频文件", systemImage: "square.and.arrow.up") }
    }
}
