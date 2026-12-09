import FlamingoCore
import SwiftUI

struct SearchView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var query = ""
    @State private var matchedTracks: [Track] = []
    @State private var matchedAlbums: [[Track]] = []
    @State private var matchedArtists: [ArtistSummary] = []

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                browseGrid
            } else if matchedTracks.isEmpty && matchedAlbums.isEmpty && matchedArtists.isEmpty {
                MusicEmptyState(
                    title: "没有找到结果",
                    message: "尝试搜索其他歌曲、艺人或专辑名称。",
                    symbol: "magnifyingglass"
                )
            } else {
                List {
                    if !matchedArtists.isEmpty {
                        Section("艺人") {
                            ForEach(matchedArtists.prefix(4)) { artist in
                                NavigationLink {
                                    ArtistDetailView(artist: artist.name)
                                } label: {
                                    HStack(spacing: 12) {
                                        ArtworkView(track: artist.coverTrack, radius: 100, tier: .thumbnail)
                                            .frame(width: 48, height: 48)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(artist.name).font(.system(size: 16, weight: .medium))
                                            Text("艺人 · \(artist.trackCount) 首歌曲").font(.system(size: 13)).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !matchedAlbums.isEmpty {
                        Section("专辑") {
                            ForEach(matchedAlbums.prefix(5), id: \.first!.albumKey) { group in
                                if let first = group.first {
                                    NavigationLink {
                                        AlbumDetailView(albumKey: first.albumKey)
                                    } label: {
                                        HStack(spacing: 12) {
                                            ArtworkView(track: first, radius: 6, tier: .thumbnail)
                                                .frame(width: 48, height: 48)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(first.album).font(.system(size: 16, weight: .medium)).lineLimit(1)
                                                Text("专辑 · \(first.albumArtist.isEmpty ? first.artist : first.albumArtist)")
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !matchedTracks.isEmpty {
                        Section("歌曲") {
                            ForEach(matchedTracks.prefix(30)) { track in
                                TrackRow(track: track) { player.play(track, in: matchedTracks) }
                                    .contextMenu { TrackActions(track: track) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "艺人、歌曲、歌词及更多")
        .task(id: "\(query)-\(library.revision)") {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                matchedTracks = []
                matchedAlbums = []
                matchedArtists = []
                return
            }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let allTracks = library.tracks
            let allAlbums = library.albums
            let allArtists = library.artistSummaries
            let (t, al, ar) = await Task.detached(priority: .userInitiated) {
                let tracks = MusicSearch.ranked(allTracks, query: trimmed)
                let albums = allAlbums.filter { $0.contains { $0.matches(trimmed) } }
                let artists = allArtists.filter { $0.name.localizedStandardContains(trimmed) }
                return (tracks, albums, artists)
            }.value
            guard !Task.isCancelled else { return }
            matchedTracks = t
            matchedAlbums = al
            matchedArtists = ar
        }
    }

    private var browseGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("浏览资料库")
                    .font(.system(size: 20, weight: .bold))
                LazyVGrid(columns: columns, spacing: 14) {
                    NavigationLink { SongsView(title: "所有歌曲") } label: {
                        SearchCategoryCard(title: "所有歌曲", subtitle: "\(library.tracks.count) 首", symbol: "music.note", colors: [Color(red: 0.98, green: 0.14, blue: 0.23), Color(red: 0.80, green: 0.09, blue: 0.36)])
                    }
                    NavigationLink { AlbumsView() } label: {
                        SearchCategoryCard(title: "专辑", subtitle: "\(library.albums.count) 张", symbol: "square.stack.fill", colors: [Color(red: 0.24, green: 0.34, blue: 0.88), Color(red: 0.45, green: 0.22, blue: 0.84)])
                    }
                    NavigationLink { ArtistsView() } label: {
                        SearchCategoryCard(title: "艺人", subtitle: "\(library.artistSummaries.count) 位", symbol: "music.mic", colors: [Color(red: 0.96, green: 0.45, blue: 0.16), Color(red: 0.88, green: 0.20, blue: 0.24)])
                    }
                    NavigationLink { SongsView(title: "收藏的歌曲", favoritesOnly: true) } label: {
                        SearchCategoryCard(title: "收藏", subtitle: "\(library.tracks.filter(\.isFavorite).count) 首", symbol: "star.fill", colors: [Color(red: 0.12, green: 0.64, blue: 0.56), Color(red: 0.08, green: 0.44, blue: 0.62)])
                    }
                }
                .buttonStyle(PressStyle())
            }
            .padding(.horizontal, MusicDesign.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }
}

private struct SearchCategoryCard: View {
    var title: String
    var subtitle: String
    var symbol: String
    var colors: [Color]

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: symbol)
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.white.opacity(0.22))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(12)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
            }
            .padding(14)
        }
        .frame(height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
