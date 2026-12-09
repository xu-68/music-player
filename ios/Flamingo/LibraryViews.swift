import FlamingoCore
import SwiftUI

struct HomeView: View {
    var settingsAction: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var recommendationIDs: [UUID] = []

    private var suggestions: [Track] {
        recommendationIDs.compactMap(library.track)
    }

    var body: some View {
        Group {
            if !library.isLoaded {
                Color(uiColor: .systemBackground).ignoresSafeArea()
            } else if library.tracks.isEmpty {
                MusicEmptyState(
                    title: "音乐，就在这里",
                    message: "将本地音乐移入“文件 → 我的 iPhone → Music → Music”，下拉或点击下方按钮即可导入。",
                    symbol: "music.note.house",
                    actionTitle: "扫描媒体库",
                    action: { Task { await library.scanMusic() } }
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        if !suggestions.isEmpty {
                            editorialShelf(title: "为你精选", tracks: suggestions)
                        }
                        if !library.recentAlbums.isEmpty {
                            recentAlbumsShelf(title: "最近添加", albums: Array(library.recentAlbums.prefix(12)))
                        }
                        if !library.playlists.isEmpty {
                            playlistsShelf(title: "我的歌单", playlists: library.playlists)
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await library.scanMusic()
                }
            }
        }
        .navigationTitle("主页")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: settingsAction) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 24, weight: .regular))
                }
                .accessibilityLabel("设置")
            }
        }
        .task(id: library.revision) {
            guard !library.tracks.isEmpty else {
                recommendationIDs = []
                return
            }
            if recommendationIDs.isEmpty || recommendationIDs.contains(where: { library.track($0) == nil }) {
                recommendationIDs = Array(library.tracks.shuffled().prefix(8).map(\.id))
            }
        }
    }

    private func editorialShelf(title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .padding(.horizontal, MusicDesign.pageInset)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(tracks) { track in
                        Button { player.play(track, in: tracks) } label: {
                            VStack(spacing: 0) {
                                ArtworkView(track: track, radius: 0, tier: .card, showBorder: false)
                                    .frame(width: 264, height: 264)
                                VStack(spacing: 3) {
                                    Text(track.title)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.system(size: 14, weight: .regular))
                                        .foregroundStyle(.white.opacity(0.74))
                                        .lineLimit(1)
                                    Text(track.album)
                                        .font(.system(size: 13, weight: .regular))
                                        .foregroundStyle(.white.opacity(0.58))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 14)
                                .background { ArtworkTint(track: track) }
                            }
                            .frame(width: 264)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                        }
                        .buttonStyle(PressStyle())
                        .contextMenu { TrackActions(track: track) }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, MusicDesign.pageInset)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func recentAlbumsShelf(title: String, albums: [[Track]]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                AlbumsView()
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(.horizontal, MusicDesign.pageInset)
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(albums, id: \.first!.albumKey) { group in
                        if let track = group.first {
                            NavigationLink {
                                AlbumDetailView(albumKey: track.albumKey)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkView(track: track, radius: 8, tier: .card)
                                        .frame(width: 164, height: 164)
                                        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.album)
                                            .font(.system(size: 15, weight: .regular))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(track.albumArtist.isEmpty ? track.artist : track.albumArtist)
                                            .font(.system(size: 14, weight: .regular))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(width: 164, alignment: .leading)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, MusicDesign.pageInset)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func playlistsShelf(title: String, playlists: [Playlist]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                PlaylistsView()
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(.horizontal, MusicDesign.pageInset)
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(id: playlist.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                PlaylistArtwork(tracks: library.tracks(for: playlist), custom: playlist.artworkFilename, tier: .card)
                                    .frame(width: 164, height: 164)
                                    .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                                Text(playlist.name)
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("\(playlist.trackIDs.count) 首歌曲")
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 164, alignment: .leading)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, MusicDesign.pageInset)
            }
        }
    }
}

struct LibraryView: View {
    var settingsAction: () -> Void
    @Environment(LibraryStore.self) private var library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    NavigationLink { PlaylistsView() } label: { LibraryCategory(title: "歌单", symbol: "music.note.list") }
                        .accessibilityIdentifier("library-playlists")
                    NavigationLink { ArtistsView() } label: { LibraryCategory(title: "艺人", symbol: "music.mic") }
                        .accessibilityIdentifier("library-artists")
                    NavigationLink { AlbumsView() } label: { LibraryCategory(title: "专辑", symbol: "square.stack") }
                        .accessibilityIdentifier("library-albums")
                    NavigationLink { SongsView(title: "歌曲") } label: { LibraryCategory(title: "歌曲", symbol: "music.note") }
                        .accessibilityIdentifier("library-songs")
                    NavigationLink { SongsView(title: "收藏的歌曲", favoritesOnly: true) } label: { LibraryCategory(title: "收藏", symbol: "star") }
                        .accessibilityIdentifier("library-favorites")
                }
                .padding(.horizontal, MusicDesign.pageInset)

                if library.isLoaded && library.tracks.isEmpty {
                    MusicEmptyState(
                        title: "你的资料库",
                        message: "把音乐移入“文件 → 我的 iPhone → Music → Music”，然后扫描媒体库。",
                        actionTitle: "扫描媒体库",
                        action: { Task { await library.scanMusic() } }
                    )
                    .frame(minHeight: 280)
                    .padding(.top, 16)
                } else if !library.recentAlbums.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("最近添加")
                            .font(.system(size: 22, weight: .bold))
                            .padding(.top, 24)
                        AlbumGrid(albums: Array(library.recentAlbums.prefix(24)))
                    }
                    .padding(.horizontal, MusicDesign.pageInset)
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable { await library.scanMusic() }
        .buttonStyle(.plain)
        .navigationTitle("资料库")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: settingsAction) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 24, weight: .regular))
                }
                .accessibilityLabel("设置")
            }
        }
    }
}

private struct LibraryCategory: View {
    var title: String
    var symbol: String
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(MusicDesign.accent)
                    .frame(width: 28)
                Text(title)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            Divider().padding(.leading, 42)
        }
    }
}

struct AlbumGrid: View {
    var albums: [[Track]]
    private let columns = [
        GridItem(.flexible(), spacing: 16, alignment: .top),
        GridItem(.flexible(), spacing: 16, alignment: .top)
    ]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            ForEach(albums, id: \.first!.albumKey) { tracks in
                if let track = tracks.first {
                    NavigationLink {
                        AlbumDetailView(albumKey: track.albumKey)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ArtworkView(track: track, radius: 8, tier: .card)
                                .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                                .padding(.bottom, 1)
                            Text(track.album)
                                .font(.system(size: 15, weight: .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(track.albumArtist.isEmpty ? track.artist : track.albumArtist)
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }
}

struct AlbumsView: View {
    @Environment(LibraryStore.self) private var library
    @State private var query = ""

    private var filtered: [[Track]] {
        guard !query.isEmpty else { return library.albums }
        return library.albums.filter { $0.contains { $0.matches(query) } }
    }

    var body: some View {
        ScrollView {
            AlbumGrid(albums: filtered)
                .padding(.horizontal, MusicDesign.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
        }
        .navigationTitle("专辑")
        .searchable(text: $query, prompt: "在专辑中搜索")
        .overlay {
            if filtered.isEmpty {
                MusicEmptyState(
                    title: query.isEmpty ? "还没有专辑" : "没有找到结果",
                    message: query.isEmpty ? "导入带有专辑标签的音频后，会在这里自动整理。" : "试试其他关键词。",
                    symbol: query.isEmpty ? "square.stack" : "magnifyingglass"
                )
            }
        }
    }
}

struct CollectionPlayButtons: View {
    var tracks: [Track]
    @Environment(PlayerStore.self) private var player

    var body: some View {
        HStack(spacing: 14) {
            Button {
                if let first = tracks.first {
                    player.play(first, in: tracks)
                    PlayerHaptics.shared.discreteSelection()
                }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MusicDesign.accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PressStyle())

            Button {
                if let first = tracks.randomElement() {
                    player.play(first, in: tracks, shuffled: true)
                    PlayerHaptics.shared.discreteSelection()
                }
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MusicDesign.accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PressStyle())
        }
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.45 : 1)
    }
}

struct SongsView: View {
    var title: String
    var ids: [UUID]? = nil
    var favoritesOnly = false
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var query = ""
    @State private var pendingDeletion: Track?
    @State private var showingDeletion = false
    @AppStorage("songSort") private var songSort = "标题"
    @AppStorage("sortDescending") private var descending = false

    private var tracks: [Track] {
        let source = ids.map { $0.compactMap(library.track) }
            ?? (SongSort(rawValue: songSort) ?? .title).sorted(library.tracks, descending: descending)
        return source.filter { (!favoritesOnly || $0.isFavorite) && $0.matches(query) }
    }

    var body: some View {
        List {
            if !tracks.isEmpty {
                CollectionPlayButtons(tracks: tracks)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 12, trailing: 20))
            }
            ForEach(tracks) { track in
                TrackRow(track: track) { player.play(track, in: tracks) }
                    .accessibilityIdentifier("song-\(track.filename)")
                    .contextMenu { TrackActions(track: track) }
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            pendingDeletion = track
                            showingDeletion = true
                        }
                        .accessibilityIdentifier("delete-song")
                    }
                    .swipeActions(edge: .leading) {
                        Button { library.toggleFavorite(track.id) } label: {
                            Label("收藏", systemImage: track.isFavorite ? "star.slash" : "star")
                        }
                        .tint(MusicDesign.accent)
                    }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .searchable(text: $query, prompt: "歌曲、艺人或专辑")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SongSortMenu(sort: $songSort, descending: $descending)
            }
        }
        .overlay {
            if tracks.isEmpty {
                MusicEmptyState(
                    title: query.isEmpty ? "还没有歌曲" : "没有找到结果",
                    message: query.isEmpty ? "这里会显示你导入的音乐。" : "试试其他歌曲、艺人或专辑名称。",
                    symbol: query.isEmpty ? "music.note" : "magnifyingglass"
                )
            }
        }
        .confirmationDialog(
            "删除这首歌曲及音乐源文件？",
            isPresented: $showingDeletion,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { track in
            Button("删除歌曲及音乐文件", role: .destructive) {
                player.removeFromLibrary(track.id)
                pendingDeletion = nil
            }
        } message: { _ in
            Text("将同时删除 Music 文件夹中的音乐源文件，并从歌单中移除。此操作无法撤销。")
        }
    }
}

struct ArtistsView: View {
    @Environment(LibraryStore.self) private var library
    @State private var query = ""

    private var artists: [ArtistSummary] {
        guard !query.isEmpty else { return library.artistSummaries }
        return library.artistSummaries.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        List(artists) { artist in
            NavigationLink {
                ArtistDetailView(artist: artist.name)
            } label: {
                HStack(spacing: 14) {
                    ArtworkView(track: artist.coverTrack, radius: 100, tier: .thumbnail)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(artist.trackCount) 首歌曲")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if library.snapshot.followedArtists.contains(artist.name) {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(MusicDesign.accent)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .listStyle(.plain)
        .navigationTitle("艺人")
        .searchable(text: $query, prompt: "在艺人中搜索")
        .overlay {
            if artists.isEmpty {
                MusicEmptyState(title: "没有找到艺人", message: "导入带有艺人标签的音频后，会在这里自动整理。", symbol: "music.mic")
            }
        }
    }
}

struct PlaylistsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var creating = false
    @State private var query = ""
    @State private var deleted: Playlist?
    @State private var editingPlaylist: Playlist?

    private var playlists: [Playlist] {
        library.playlists
            .filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .sorted {
                if ($0.isPinned == true) != ($1.isPinned == true) { return $0.isPinned == true }
                if $0.isPinned == true { return ($0.pinOrder ?? .max) < ($1.pinOrder ?? .max) }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    var body: some View {
        List {
            Button { creating = true } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemFill))
                        .frame(width: 58, height: 58)
                        .overlay {
                            Image(systemName: "plus")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(MusicDesign.accent)
                        }
                    Text("新建歌单")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(MusicDesign.accent)
                }
                .padding(.vertical, 3)
            }
            .accessibilityIdentifier("new-playlist")

            NavigationLink {
                SongsView(title: "收藏的歌曲", favoritesOnly: true)
            } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(MusicDesign.accent.gradient)
                        .frame(width: 58, height: 58)
                        .overlay {
                            Image(systemName: "star.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("收藏的歌曲").font(.system(size: 17, weight: .regular))
                        Text("\(library.tracks.filter(\.isFavorite).count) 首歌曲")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 3)
            }

            ForEach(playlists) { playlist in
                NavigationLink { PlaylistDetailView(id: playlist.id) } label: {
                    HStack(spacing: 12) {
                        PlaylistArtwork(tracks: library.tracks(for: playlist), custom: playlist.artworkFilename, tier: .thumbnail)
                            .frame(width: 58, height: 58)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.name).font(.system(size: 17, weight: .regular)).lineLimit(1)
                            Text("\(playlist.trackIDs.count) 首歌曲").font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                        if playlist.isPinned == true {
                            Spacer()
                            Image(systemName: "pin.fill").font(.caption).foregroundStyle(MusicDesign.accent)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .contextMenu {
                    Button(playlist.isPinned == true ? "取消置顶" : "置顶", systemImage: "pin") { library.togglePin(playlist.id) }
                    Button("编辑歌单", systemImage: "pencil") { editingPlaylist = playlist }
                    Button("接下来播放", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        player.enqueue(library.tracks(for: playlist).map(\.id), next: true)
                    }
                    Button("添加到歌单", systemImage: "text.badge.plus") {
                        library.playlistAddition = PlaylistAddition(trackIDs: playlist.trackIDs)
                    }
                    Button("删除", role: .destructive) { deleted = playlist; library.deletePlaylist(playlist.id) }
                }
                .moveDisabled(playlist.isPinned != true || !query.isEmpty)
            }
            .onDelete { offsets in
                let values = offsets.map { playlists[$0] }
                for value in values { deleted = value; library.deletePlaylist(value.id) }
            }
            .onMove { from, to in
                var pins = playlists.filter { $0.isPinned == true }
                let valid = IndexSet(from.filter { $0 < pins.count })
                pins.move(fromOffsets: valid, toOffset: min(to, pins.count))
                library.reorderPins(pins.map(\.id))
            }
        }
        .listStyle(.plain)
        .navigationTitle("歌单")
        .searchable(text: $query, prompt: "在歌单中搜索")
        .safeAreaInset(edge: .bottom) {
            if let value = deleted {
                HStack {
                    Text("已删除“\(value.name)”").lineLimit(1)
                    Spacer()
                    Button("撤销") { library.restorePlaylist(value); deleted = nil }
                    Button("完成") { deleted = nil }
                }
                .font(.subheadline)
                .padding()
                .background(.regularMaterial)
            }
        }
        .sheet(isPresented: $creating) { PlaylistEditor() }
        .sheet(item: $editingPlaylist) { PlaylistEditor(playlist: $0) }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
    }
}

private struct PlaylistTrackOccurrence: Identifiable {
    var position: Int
    var track: Track
    var id: Int { position }
}

struct PlaylistDetailView: View {
    let id: UUID
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var editing = false
    @State private var sort = "手动顺序"
    @State private var descending = false

    private var playlist: Playlist? { library.playlists.first { $0.id == id } }
    private var tracks: [Track] {
        let values = playlist.map(library.tracks(for:)) ?? []
        return sort == "最近添加"
            ? SongSort.modified.sorted(values, descending: descending)
            : SongSort(rawValue: sort)?.sorted(values, descending: descending) ?? (descending ? Array(values.reversed()) : values)
    }

    private var occurrences: [PlaylistTrackOccurrence] {
        let source = (playlist?.trackIDs ?? []).enumerated().compactMap { index, id in
            library.track(id).map { PlaylistTrackOccurrence(position: index, track: $0) }
        }
        var positions = Dictionary(grouping: source, by: { $0.track.id })
        return tracks.compactMap { track in
            guard var matches = positions[track.id], !matches.isEmpty else { return nil }
            let value = matches.removeFirst(); positions[track.id] = matches; return value
        }
    }

    var body: some View {
        List {
            if let playlist {
                VStack(spacing: 12) {
                    PlaylistArtwork(tracks: library.tracks(for: playlist), custom: playlist.artworkFilename, tier: .card)
                        .frame(width: 230, height: 230)
                        .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
                    Text(playlist.name)
                        .font(.system(size: 21, weight: .bold))
                        .multilineTextAlignment(.center)
                    if let description = playlist.description, !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    CollectionPlayButtons(tracks: tracks)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 12, trailing: 20))
            }

            ForEach(Array(occurrences.enumerated()), id: \.element.id) { index, occurrence in
                TrackRow(track: occurrence.track) { player.play(occurrence.track, in: tracks, startingAt: index) }
                    .contextMenu { TrackActions(track: occurrence.track) }
                    .moveDisabled(sort != "手动顺序" || descending)
            }
            .onDelete { offsets in
                guard var value = playlist else { return }
                let visible = occurrences
                let positions = IndexSet(offsets.map { visible[$0].position })
                value.trackIDs.remove(atOffsets: positions)
                library.updatePlaylist(value)
            }
            .onMove { from, to in
                guard var value = playlist, sort == "手动顺序", !descending else { return }
                let displayed = occurrences
                let positions = IndexSet(from.map { displayed[$0].position })
                let destination = to < displayed.count ? displayed[to].position : value.trackIDs.count
                value.trackIDs.move(fromOffsets: positions, toOffset: destination)
                library.updatePlaylist(value)
            }
        }
        .listStyle(.plain)
        .navigationTitle(playlist?.name ?? "歌单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SongSortMenu(sort: $sort, descending: $descending, manual: true) }
            ToolbarItem(placement: .topBarTrailing) { Button("编辑歌单", systemImage: "pencil") { editing = true } }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let playlist {
                        Button(playlist.isPinned == true ? "取消置顶" : "置顶", systemImage: "pin") { library.togglePin(playlist.id) }
                        Button("接下来播放", systemImage: "text.line.first.and.arrowtriangle.forward") {
                            player.enqueue(library.tracks(for: playlist).map(\.id), next: true)
                        }
                        Button("添加到歌单", systemImage: "text.badge.plus") {
                            library.playlistAddition = PlaylistAddition(trackIDs: playlist.trackIDs)
                        }
                    }
                } label: { Image(systemName: "ellipsis") }
            }
        }
        .sheet(isPresented: $editing) { PlaylistEditor(playlist: playlist) }
    }
}

struct SongSortMenu: View {
    @Binding var sort: String
    @Binding var descending: Bool
    var manual = false
    var body: some View {
        Menu {
            Picker("排序", selection: $sort) {
                if manual { Text("手动顺序").tag("手动顺序"); Text("最近添加").tag("最近添加") }
                ForEach(SongSort.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
            }
            Toggle("降序", isOn: $descending)
        } label: { Label("排序", systemImage: "arrow.up.arrow.down") }
    }
}
