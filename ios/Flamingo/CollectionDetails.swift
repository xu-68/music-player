import FlamingoCore
import SwiftUI

struct AlbumDetailView: View {
    let albumKey: String
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var titleOrder = false
    @State private var descending = false

    private var album: [Track] { library.albumTracks(for: albumKey) }
    private var tracks: [Track] {
        titleOrder
            ? SongSort.title.sorted(album, descending: descending)
            : (descending ? Array(album.reversed()) : album)
    }

    private var firstTrack: Track? { album.first }
    private var albumArtistName: String {
        guard let first = firstTrack else { return "" }
        return first.albumArtist.isEmpty ? first.artist : first.albumArtist
    }

    private var metadataLine: String {
        var parts: [String] = []
        if let genre = firstTrack?.genre, !genre.isEmpty { parts.append(genre) }
        if let year = firstTrack?.year, !year.isEmpty { parts.append(String(year.prefix(4))) }
        if album.contains(where: \.isLossless) { parts.append("无损") }
        return parts.joined(separator: " · ")
    }

    private var totalMinutes: Int {
        max(1, Int(album.reduce(0) { $0 + $1.duration } / 60))
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                // Classic iOS 18 Apple Music centered Album Header
                VStack(spacing: 10) {
                    ArtworkView(track: firstTrack, radius: 10, tier: .full)
                        .frame(width: 236, height: 236)
                        .shadow(color: .black.opacity(0.22), radius: 22, y: 12)
                        .padding(.top, 8)
                        .padding(.bottom, 6)

                    Text(firstTrack?.album ?? "专辑")
                        .font(.system(size: 21, weight: .bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.primary)

                    if !albumArtistName.isEmpty {
                        NavigationLink {
                            ArtistDetailView(artist: albumArtistName)
                        } label: {
                            Text(albumArtistName)
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(MusicDesign.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    if !metadataLine.isEmpty {
                        Text(metadataLine)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }

                    CollectionPlayButtons(tracks: tracks)
                        .padding(.top, 10)
                }
                .padding(.horizontal, MusicDesign.pageInset)
                .padding(.bottom, 20)

                Divider().padding(.leading, MusicDesign.pageInset)

                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    TrackRow(
                        track: track,
                        showArtwork: false,
                        number: track.trackNumber > 0 ? track.trackNumber : index + 1
                    ) {
                        player.play(track, in: tracks)
                    }
                    .padding(.horizontal, MusicDesign.pageInset)
                    .contextMenu { TrackActions(track: track) }
                    Divider().padding(.leading, 56)
                }

                if !album.isEmpty {
                    Text("\(album.count) 首歌曲，\(totalMinutes) 分钟")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, MusicDesign.pageInset)
                        .padding(.top, 16)
                        .padding(.bottom, 28)
                }
            }
        }
        .navigationTitle(firstTrack?.album ?? "专辑")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    album.allSatisfy(\.isFavorite) ? "取消收藏专辑" : "收藏专辑",
                    systemImage: album.allSatisfy(\.isFavorite) ? "star.fill" : "star"
                ) {
                    library.setFavorite(album.map(\.id), value: !album.allSatisfy(\.isFavorite))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("按标题排序", isOn: $titleOrder)
                    Toggle("降序", isOn: $descending)
                    CollectionActions(tracks: album)
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

struct ArtistDetailView: View {
    let artist: String
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player

    private var catalog: ArtistCatalog {
        ArtistCatalog.build(library.tracks, artist: artist, separators: ",")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                ArtistHeroHeader(track: catalog.songs.first, artist: artist, tracks: catalog.songs)

                VStack(alignment: .leading, spacing: 10) {
                    NavigationLink {
                        SongsView(title: artist, ids: catalog.songs.map(\.id))
                    } label: {
                        HStack(spacing: 4) {
                            Text("歌曲").font(.system(size: 22, weight: .bold)).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.tertiary)
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)

                    ForEach(Array(catalog.songs.prefix(5))) { track in
                        TrackRow(track: track) { player.play(track, in: catalog.songs) }
                            .contextMenu { TrackActions(track: track) }
                        Divider().padding(.leading, 60)
                    }
                }
                .padding(.horizontal, MusicDesign.pageInset)

                releases("专辑", groups: catalog.albums)
                releases("单曲与 EP", groups: catalog.singles)
                releases("参与的专辑", groups: catalog.featured)
            }
            .padding(.bottom, 28)
        }
        .navigationTitle(artist)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    library.snapshot.followedArtists.contains(artist) ? "取消关注" : "关注",
                    systemImage: library.snapshot.followedArtists.contains(artist) ? "star.fill" : "star"
                ) {
                    library.toggleFollow(artist)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu { CollectionActions(tracks: catalog.songs) } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }

    @ViewBuilder private func releases(_ title: String, groups: [[Track]]) -> some View {
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .padding(.horizontal, MusicDesign.pageInset)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(groups, id: \.first!.albumKey) { tracks in
                            if let track = tracks.first {
                                NavigationLink { AlbumDetailView(albumKey: track.albumKey) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        ArtworkView(track: track, radius: 8, tier: .card)
                                            .frame(width: 158, height: 158)
                                        Text(track.album)
                                            .font(.system(size: 15))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if let year = track.year {
                                            Text(String(year.prefix(4)))
                                                .font(.system(size: 13))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(width: 158, alignment: .leading)
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                    }
                    .padding(.horizontal, MusicDesign.pageInset)
                }
            }
        }
    }
}

private struct ArtistHeroHeader: View {
    var track: Track?
    var artist: String
    var tracks: [Track]
    @Environment(PlayerStore.self) private var player

    var body: some View {
        ZStack(alignment: .bottom) {
            ArtworkView(track: track, radius: 0, tier: .full, showBorder: false, square: false)
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .clipped()
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.08), location: 0),
                            .init(color: .black.opacity(0.28), location: 0.55),
                            .init(color: .black.opacity(0.72), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(artist)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text("\(tracks.count) 首歌曲")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer()
                Button {
                    if let first = tracks.first {
                        player.play(first, in: tracks)
                        PlayerHaptics.shared.discreteSelection()
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(MusicDesign.accent, in: Circle())
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                }
                .buttonStyle(PressStyle())
                .disabled(tracks.isEmpty)
                .accessibilityLabel("播放")
            }
            .padding(.horizontal, MusicDesign.pageInset)
            .padding(.bottom, 18)
        }
        .frame(height: 300)
        .clipped()
    }
}

struct CollectionActions: View {
    var tracks: [Track]
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    var body: some View {
        Button("添加到歌单", systemImage: "text.badge.plus") { library.playlistAddition = PlaylistAddition(trackIDs: tracks.map(\.id)) }
        Button("接下来播放", systemImage: "text.line.first.and.arrowtriangle.forward") { player.enqueue(tracks.map(\.id), next: true) }
        Button("最后播放", systemImage: "text.line.last.and.arrowtriangle.forward") { player.enqueue(tracks.map(\.id), next: false) }
    }
}
