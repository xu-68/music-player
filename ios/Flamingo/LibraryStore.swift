import AVFoundation
import CryptoKit
import FlamingoCore
import Observation
import UIKit

enum LibraryPaths {
    static let root = URL.documentsDirectory.appending(
        path: ProcessInfo.processInfo.arguments.contains("--ui-testing") ? "FlamingoUITests" : "Flamingo",
        directoryHint: .isDirectory)
    static let audio = ProcessInfo.processInfo.arguments.contains("--ui-testing")
        ? root.appending(path: "Music", directoryHint: .isDirectory)
        : URL.documentsDirectory.appending(path: "Music", directoryHint: .isDirectory)
    static func musicFile(_ name: String) throws -> URL {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CocoaError(.fileReadNoPermission)
        }
        var file = audio.resolvingSymlinksInPath().standardizedFileURL
        for part in parts {
            file.append(path: String(part))
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            if attributes?[.type] as? FileAttributeType == .typeSymbolicLink {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        return file
    }
    static let artwork = root.appending(path: "Artwork", directoryHint: .isDirectory)
    static let lyrics = root.appending(path: "Lyrics", directoryHint: .isDirectory)
    static let decoded = root.appending(path: "Decoded", directoryHint: .isDirectory)
    static let database = root.appending(path: "Library.json")
    static func prepare() throws {
        for url in [root, audio, artwork, lyrics, decoded] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let legacy = root.appending(path: "Audio", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: legacy.path) {
            for source in try FileManager.default.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) {
                let target = audio.appending(path: source.lastPathComponent)
                if FileManager.default.fileExists(atPath: target.path) {
                    guard try Data(contentsOf: source) == Data(contentsOf: target) else { throw CocoaError(.fileWriteFileExists) }
                    try FileManager.default.removeItem(at: source)
                } else { try FileManager.default.moveItem(at: source, to: target) }
            }
            try FileManager.default.removeItem(at: legacy)
        }
    }
}

struct ImportReport: Sendable {
    var imported = 0
    var duplicates = 0
    var failures: [String] = []
    var message: String {
        var parts = ["扫描完成：新增 \(imported) 首歌曲"]
        if duplicates > 0 { parts.append("跳过 \(duplicates) 首重复歌曲") }
        parts += failures
        return parts.joined(separator: "\n")
    }
}

struct ArtistSummary: Identifiable, Hashable, Sendable {
    var name: String
    var coverTrack: Track?
    var trackCount: Int
    var id: String { name }
}

enum LibraryDestination: Hashable {
    case artist(String)
    case album(String)
}

private actor LibraryDisk {
    func load() throws -> LibrarySnapshot? {
        try LibraryPaths.prepare()
        guard FileManager.default.fileExists(atPath: LibraryPaths.database.path) else { return nil }
        let data = try Data(contentsOf: LibraryPaths.database)
        var loaded = try JSONDecoder().decode(LibrarySnapshot.self, from: data)
        guard loaded.version == 1 else { throw CocoaError(.coderReadCorrupt) }
        loaded.folders = []
        loaded.hiddenDirectories = []
        return loaded
    }

    func save(_ snapshot: LibrarySnapshot) throws {
        try LibraryPaths.prepare()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(snapshot).write(to: LibraryPaths.database, options: .atomic)
    }
}

private struct SidecarKey: Hashable, Sendable {
    var directory: String
    var stem: String
}

private struct SidecarAttachment: Sendable {
    var trackID: UUID
    var lyricsFilename: String
    var manual: Bool
}

private struct ScanOutcome: Sendable {
    var tracks: [Track]
    var removedTrackIDs: Set<UUID>
    var report: ImportReport
    var mutated: Bool
}

actor AudioImporter {
    static let extensions: Set<String> = ["mp3", "m4a", "mp4", "aac", "wav", "wave", "flac", "alac", "aif", "aiff", "caf", "ogg", "oga", "opus", "wma", "ape", "wv", "tta", "tak", "mka", "ac3", "dts", "amr", "mp2", "mpc", "3gp"]
    static let lyricExtensions: Set<String> = ["ttml", "xml", "lrc"]

    func files(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    func managedFiles() throws -> [URL] {
        var failure: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: LibraryPaths.audio,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, error in failure = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }
        var result: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if values.isRegularFile == true { result.append(url) }
        }
        if let failure { throw failure }
        return result.sorted { $0.path < $1.path }
    }

    fileprivate func processImport(
        urls: [URL],
        existingTracks: [Track],
        folderID: UUID?,
        managed: Bool,
        systemOnly: Bool,
        onProgress: @Sendable (String) async -> Void
    ) async -> ScanOutcome {
        var workingTracks = existingTracks
        var indexByFilename: [String: Int] = [:]
        indexByFilename.reserveCapacity(workingTracks.count)
        for (idx, track) in workingTracks.enumerated() {
            indexByFilename[track.filename] = idx
        }

        // Pre-index all sidecar lyric files in O(N) instead of O(N^2).
        var sidecarsByKey: [SidecarKey: [URL]] = [:]
        var allSidecars: [URL] = []
        var audioURLs: [URL] = []
        audioURLs.reserveCapacity(urls.count)

        for url in urls {
            let ext = url.pathExtension.lowercased()
            if Self.extensions.contains(ext) {
                audioURLs.append(url)
            } else if Self.lyricExtensions.contains(ext) {
                allSidecars.append(url)
                let key = SidecarKey(
                    directory: url.deletingLastPathComponent().standardizedFileURL.path,
                    stem: url.deletingPathExtension().lastPathComponent.lowercased()
                )
                sidecarsByKey[key, default: []].append(url)
            }
        }

        let base = LibraryPaths.audio.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var report = ImportReport()
        var mutated = false
        var lastProgressTick: TimeInterval = 0

        for (index, url) in audioURLs.enumerated() {
            let now = ProcessInfo.processInfo.systemUptime
            if index == 0 || now - lastProgressTick >= 0.08 {
                lastProgressTick = now
                await onProgress("\(index + 1) / \(audioURLs.count) · \(url.lastPathComponent)")
            }

            do {
                let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
                let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let managedFilename = (managed && resolvedPath.hasPrefix(base)) ? String(resolvedPath.dropFirst(base.count)) : nil

                var track: Track
                var didChangeTrack = false
                if let managedFilename,
                   let existingIndex = indexByFilename[managedFilename],
                   workingTracks[existingIndex].modifiedAt == values.contentModificationDate,
                   workingTracks[existingIndex].sourceByteCount == values.fileSize {
                    track = workingTracks[existingIndex]
                } else {
                    track = try await importAudio(url, systemOnly: systemOnly, managed: managed)
                    didChangeTrack = true
                }

                let sourceDirPath = url.deletingLastPathComponent().path
                if track.sourceDirectory != sourceDirPath || track.sourceFolderID != folderID {
                    track.sourceDirectory = sourceDirPath
                    track.sourceFolderID = folderID
                    didChangeTrack = true
                }

                if let existingIndex = indexByFilename[track.filename] {
                    let existing = workingTracks[existingIndex]
                    if managed {
                        if didChangeTrack {
                            track.id = existing.id
                            track.addedAt = existing.addedAt
                            track.isFavorite = existing.isFavorite
                            track.lyricsFilename = existing.lyricsFilename
                            track.manualLyrics = existing.manualLyrics
                            if track.artworkFilename == nil { track.artworkFilename = existing.artworkFilename }
                            workingTracks[existingIndex] = track
                            mutated = true
                        } else {
                            track = existing
                        }
                    } else {
                        track = existing
                    }
                    report.duplicates += 1
                } else {
                    indexByFilename[track.filename] = workingTracks.count
                    workingTracks.append(track)
                    report.imported += 1
                    mutated = true
                }

                let key = SidecarKey(
                    directory: url.deletingLastPathComponent().standardizedFileURL.path,
                    stem: url.deletingPathExtension().lastPathComponent.lowercased()
                )
                if let candidates = sidecarsByKey[key], let trackIdx = indexByFilename[track.filename] {
                    for ext in ["ttml", "xml", "lrc"] {
                        if let sidecar = candidates.first(where: { $0.pathExtension.lowercased() == ext }) {
                            if let attached = attachSidecarOffMain(sidecar, track: workingTracks[trackIdx], manually: false) {
                                workingTracks[trackIdx].lyricsFilename = attached.lyricsFilename
                                workingTracks[trackIdx].manualLyrics = attached.manual
                                mutated = true
                                break
                            }
                        }
                    }
                }
            } catch {
                report.failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }

        // Match standalone sidecars without quadratic scans.
        if !allSidecars.isEmpty {
            var indicesByStem: [String: [Int]] = [:]
            for (idx, track) in workingTracks.enumerated() {
                if let orig = track.originalFilename {
                    let stem = (orig as NSString).deletingPathExtension
                    indicesByStem[stem, default: []].append(idx)
                }
            }
            for sidecar in allSidecars {
                let stem = sidecar.deletingPathExtension().lastPathComponent
                guard let matchIndices = indicesByStem[stem], !matchIndices.isEmpty else { continue }
                let sidecarDir = sidecar.deletingLastPathComponent().path
                let siblingIndices = matchIndices.filter { workingTracks[$0].sourceDirectory == sidecarDir }
                let targetIndices = (siblingIndices.isEmpty && folderID == nil && matchIndices.count == 1) ? matchIndices : siblingIndices
                for idx in targetIndices {
                    if sidecar.pathExtension.lowercased() == "lrc",
                       let name = workingTracks[idx].lyricsFilename,
                       ["ttml", "xml"].contains((name as NSString).pathExtension) {
                        continue
                    }
                    if let attached = attachSidecarOffMain(sidecar, track: workingTracks[idx], manually: false) {
                        workingTracks[idx].lyricsFilename = attached.lyricsFilename
                        workingTracks[idx].manualLyrics = attached.manual
                        mutated = true
                    }
                }
            }
        }

        var removedIDs = Set<UUID>()
        if managed {
            for track in workingTracks {
                guard let fileURL = try? LibraryPaths.musicFile(track.filename) else { continue }
                if !FileManager.default.fileExists(atPath: fileURL.path) {
                    removedIDs.insert(track.id)
                    mutated = true
                }
            }
        }

        return ScanOutcome(tracks: workingTracks, removedTrackIDs: removedIDs, report: report, mutated: mutated)
    }

    private func attachSidecarOffMain(_ url: URL, track: Track, manually: Bool) -> SidecarAttachment? {
        if !manually && track.manualLyrics == true { return nil }
        let ext = url.pathExtension.lowercased()
        let name = track.id.uuidString + "." + ext
        let targetURL = LibraryPaths.lyrics.appending(path: name)

        // Skip re-parsing & rewriting if already attached and source file is not newer.
        if !manually,
           track.lyricsFilename == name,
           FileManager.default.fileExists(atPath: targetURL.path),
           let srcDate = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           let dstDate = try? targetURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           dstDate >= srcDate {
            return nil
        }

        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
                  !LyricsParser.parse(text).isEmpty else {
                return nil
            }
            try data.write(to: targetURL, options: .atomic)
            return SidecarAttachment(trackID: track.id, lyricsFilename: name, manual: manually)
        } catch {
            return nil
        }
    }

    func importAudio(_ source: URL, systemOnly: Bool, managed: Bool = false) async throws -> Track {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        try LibraryPaths.prepare()
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty { hasher.update(data: chunk) }
        let fingerprint = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let base = LibraryPaths.audio.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let sourcePath = source.resolvingSymlinksInPath().standardizedFileURL.path
        if managed && !sourcePath.hasPrefix(base) { throw CocoaError(.fileReadNoPermission) }
        let filename = managed ? String(sourcePath.dropFirst(base.count)) : fingerprint + "." + source.pathExtension.lowercased()
        let destination = try LibraryPaths.musicFile(filename)
        let exists = FileManager.default.fileExists(atPath: destination.path)
        if !exists {
            let staging = LibraryPaths.audio.appending(path: UUID().uuidString + ".importing")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: source, to: staging)
            try FileManager.default.moveItem(at: staging, to: destination)
        }
        do {
            var asset = AVURLAsset(url: destination)
            let playable = (try? await asset.load(.isPlayable)) ?? false
            let systemTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            var decodedName: String?
            var fallbackTags: [String: String] = [:]
            let probedCover = URL.temporaryDirectory.appending(path: UUID().uuidString + ".cover")
            defer { try? FileManager.default.removeItem(at: probedCover) }
            if (!playable || systemTracks.isEmpty) && !systemOnly {
                let name = fingerprint + ".caf"
                fallbackTags = try NativeDecoder.decode(destination, output: LibraryPaths.decoded.appending(path: name))
                decodedName = name
                asset = AVURLAsset(url: LibraryPaths.decoded.appending(path: name))
            } else {
                fallbackTags = (try? NativeDecoder.probe(destination, cover: probedCover)) ?? [:]
            }
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard !audioTracks.isEmpty, try await asset.load(.isPlayable) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let metadata = try await asset.load(.commonMetadata)
            func string(_ key: AVMetadataKey) async -> String? {
                guard let item = metadata.first(where: { $0.commonKey == key }) else { return nil }
                return try? await item.load(.stringValue)
            }
            let duration = try await asset.load(.duration).seconds
            var track = Track(title: await string(.commonKeyTitle) ?? source.deletingPathExtension().lastPathComponent,
                              artist: await string(.commonKeyArtist) ?? "未知艺人",
                              album: await string(.commonKeyAlbumName) ?? "未知专辑", filename: filename,
                              duration: duration.isFinite ? duration : 0)
            track.originalFilename = source.lastPathComponent
            track.sourceDirectory = source.deletingLastPathComponent().path
            track.modifiedAt = try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            track.sourceByteCount = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize
            track.decodedFilename = decodedName
            if !fallbackTags.isEmpty {
                track.title = fallbackTags["title"] ?? track.title
                track.artist = fallbackTags["artist"] ?? track.artist
                track.album = fallbackTags["album"] ?? track.album
                track.albumArtist = fallbackTags["album_artist"] ?? fallbackTags["albumartist"] ?? ""
                track.embeddedLyrics = fallbackTags["lyrics"] ?? fallbackTags["LYRICS"]
                track.trackNumber = Int((fallbackTags["track"] ?? "0").split(separator: "/").first ?? "0") ?? 0
                track.discNumber = Int((fallbackTags["disc"] ?? "0").split(separator: "/").first ?? "0") ?? 0
                track.codec = fallbackTags["codec"]
                track.sampleRate = fallbackTags["sampleRate"].flatMap(Double.init)
                track.bitsPerSample = fallbackTags["bitsPerSample"].flatMap(Int.init)
                track.bitRate = fallbackTags["bitRate"].flatMap(Int.init)
                track.genre = fallbackTags["genre"]; track.composer = fallbackTags["composer"]
                track.writer = fallbackTags["writer"]; track.author = fallbackTags["author"]; track.year = fallbackTags["date"]
                if let decodedName {
                    let cover = LibraryPaths.decoded.appending(path: decodedName).appendingPathExtension("cover")
                    if FileManager.default.fileExists(atPath: cover.path) {
                        let name = fingerprint + ".cover"
                        let target = LibraryPaths.artwork.appending(path: name)
                        try? FileManager.default.removeItem(at: target)
                        try FileManager.default.moveItem(at: cover, to: target)
                        track.artworkFilename = name
                    }
                }
            } else if let audio = audioTracks.first,
                      let formats = try? await audio.load(.formatDescriptions), let format = formats.first,
                      let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                track.sampleRate = description.mSampleRate
                track.bitsPerSample = Int(description.mBitsPerChannel)
                let code = description.mFormatID
                track.codec = String(bytes: [UInt8((code >> 24) & 255), UInt8((code >> 16) & 255), UInt8((code >> 8) & 255), UInt8(code & 255)], encoding: .ascii)
                track.bitRate = (try? await audio.load(.estimatedDataRate)).map { Int($0) }
            }
            if FileManager.default.fileExists(atPath: probedCover.path) {
                let name = fingerprint + ".cover"
                let target = LibraryPaths.artwork.appending(path: name)
                try Data(contentsOf: probedCover).write(to: target, options: .atomic)
                track.artworkFilename = name
            }
            if let item = metadata.first(where: { $0.commonKey == .commonKeyArtwork }),
               let data = try? await item.load(.dataValue), let image = UIImage(data: data) {
                let size = image.size
                let scale = min(1, 1000 / max(size.width, size.height))
                let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
                let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: size.width * scale, height: size.height * scale), format: format)
                    .image { _ in image.draw(in: CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))) }
                if let jpeg = thumbnail.jpegData(compressionQuality: 0.88) {
                    let name = fingerprint + ".jpg"
                    try jpeg.write(to: LibraryPaths.artwork.appending(path: name), options: .atomic)
                    track.artworkFilename = name
                }
            }
            let allMetadata = try await asset.load(.metadata)
            for item in allMetadata {
                let key = item.identifier?.rawValue ?? String(describing: item.key)
                let tag = (item.key as? String ?? key).lowercased()
                let common = item.commonKey
                if common == .commonKeyType { track.genre = try? await item.load(.stringValue) }
                if common == .commonKeyAuthor { track.author = try? await item.load(.stringValue) }
                if common == .commonKeyCreator { track.composer = try? await item.load(.stringValue) }
                if common == .commonKeyCreationDate { track.year = try? await item.load(.stringValue) }
                if tag.contains("tpe2") || tag.contains("albumartist") || tag.contains("album_artist") { track.albumArtist = (try? await item.load(.stringValue)) ?? track.albumArtist }
                if tag.contains("tcom") || tag.contains("composer") || tag.contains("©wrt") { track.composer = try? await item.load(.stringValue) }
                if tag.contains("text") || tag.contains("writer") { track.writer = try? await item.load(.stringValue) }
                if tag.contains("author") { track.author = try? await item.load(.stringValue) }
                if tag.contains("tcon") || tag.contains("genre") || tag.contains("©gen") { track.genre = try? await item.load(.stringValue) }
                if tag == "date" || tag.contains("tyer") || tag.contains("tdrc") || tag.contains("tdrl") || tag.contains("©day") { track.year = try? await item.load(.stringValue) }
                if key.contains("aART") { track.albumArtist = (try? await item.load(.stringValue)) ?? "" }
                if key.localizedCaseInsensitiveContains("lyrics") || key.contains("©lyr") || key.contains("USLT") {
                    track.embeddedLyrics = try? await item.load(.stringValue)
                }
                if key.contains("trkn"), let data = try? await item.load(.dataValue), data.count >= 4 {
                    track.trackNumber = Int(data[2]) * 256 + Int(data[3])
                }
                if key.contains("disk"), let data = try? await item.load(.dataValue), data.count >= 4 {
                    track.discNumber = Int(data[2]) * 256 + Int(data[3])
                }
            }
            return track
        } catch {
            if !exists { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
    }
}

@MainActor @Observable final class LibraryStore {
    private(set) var snapshot = LibrarySnapshot()
    private(set) var isLoaded = false
    private(set) var importing = false
    private(set) var importProgress = ""
    private(set) var revision = 0
    var errorMessage: String?
    var importMessage: String?
    var playlistAddition: PlaylistAddition?
    var navigationTarget: LibraryDestination?

    // Precomputed O(1) indices rebuilt whenever snapshot changes.
    private(set) var tracks: [Track] = []
    private(set) var albums: [[Track]] = []
    private(set) var recentAlbums: [[Track]] = []
    private(set) var artistSummaries: [ArtistSummary] = []

    @ObservationIgnored private var trackByID: [UUID: Track] = [:]
    @ObservationIgnored private var albumByKey: [String: [Track]] = [:]
    @ObservationIgnored private let disk = LibraryDisk()
    @ObservationIgnored private let importer = AudioImporter()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var ready = true
    @ObservationIgnored private var lastAutoScanTime: TimeInterval = 0

    init(deferLoad: Bool = false) {
        if !deferLoad {
            loadSynchronously()
        }
    }

    private func loadSynchronously() {
        do {
            try LibraryPaths.prepare()
            if FileManager.default.fileExists(atPath: LibraryPaths.database.path) {
                var loaded = try JSONDecoder().decode(LibrarySnapshot.self, from: Data(contentsOf: LibraryPaths.database))
                guard loaded.version == 1 else { throw CocoaError(.coderReadCorrupt) }
                loaded.folders = []
                loaded.hiddenDirectories = []
                snapshot = loaded
            }
            isLoaded = true
            rebuildIndices()
        } catch {
            ready = false
            isLoaded = true
            errorMessage = "资料库读取失败，为保护原有数据，已停止写入。请先备份应用 Documents/Flamingo：\(error.localizedDescription)"
        }
    }

    func bootstrap() async {
        guard !isLoaded else { return }
        do {
            if let loaded = try await disk.load() {
                snapshot = loaded
            }
            isLoaded = true
            rebuildIndices()
        } catch {
            ready = false
            isLoaded = true
            errorMessage = "资料库读取失败，为保护原有数据，已停止写入。请先备份应用 Documents/Flamingo：\(error.localizedDescription)"
        }
    }

    private func rebuildIndices() {
        let hidden = Set(snapshot.hiddenDirectories)
        let visibleTracks: [Track] = hidden.isEmpty
            ? snapshot.tracks
            : snapshot.tracks.filter { !hidden.contains($0.sourceDirectory ?? "") }

        var idMap: [UUID: Track] = [:]
        idMap.reserveCapacity(snapshot.tracks.count)
        for track in snapshot.tracks {
            idMap[track.id] = track
        }

        let groupedAlbums = Dictionary(grouping: visibleTracks, by: \.albumKey)
        var sortedAlbums: [[Track]] = []
        sortedAlbums.reserveCapacity(groupedAlbums.count)
        var albumLookup: [String: [Track]] = [:]
        albumLookup.reserveCapacity(groupedAlbums.count)

        for (key, group) in groupedAlbums {
            let ordered = group.sorted { ($0.discNumber, $0.trackNumber, $0.title) < ($1.discNumber, $1.trackNumber, $1.title) }
            sortedAlbums.append(ordered)
            albumLookup[key] = ordered
        }

        sortedAlbums.sort { $0[0].album.localizedStandardCompare($1[0].album) == .orderedAscending }

        let recent = sortedAlbums.sorted { lhs, rhs in
            let lDate = lhs.map(\.addedAt).max() ?? .distantPast
            let rDate = rhs.map(\.addedAt).max() ?? .distantPast
            if lDate == rDate {
                return lhs[0].album.localizedStandardCompare(rhs[0].album) == .orderedAscending
            }
            return lDate > rDate
        }

        var artistBuckets: [String: (cover: Track?, count: Int)] = [:]
        for track in visibleTracks {
            for name in artists(for: track) {
                var entry = artistBuckets[name] ?? (nil, 0)
                if entry.cover == nil && track.artworkFilename != nil {
                    entry.cover = track
                } else if entry.cover == nil {
                    entry.cover = track
                }
                entry.count += 1
                artistBuckets[name] = entry
            }
        }
        let followed = Set(snapshot.followedArtists)
        let sortedArtists = artistBuckets.map { ArtistSummary(name: $0.key, coverTrack: $0.value.cover, trackCount: $0.value.count) }
            .sorted {
                let a = followed.contains($0.name), b = followed.contains($1.name)
                return a == b ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : a
            }

        self.trackByID = idMap
        self.albumByKey = albumLookup
        self.tracks = visibleTracks
        self.albums = sortedAlbums
        self.recentAlbums = recent
        self.artistSummaries = sortedArtists
        self.revision &+= 1
    }

    var playlists: [Playlist] { snapshot.playlists }

    func artists(for track: Track) -> [String] {
        let values = track.artist.components(separatedBy: CharacterSet(charactersIn: ","))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return values.isEmpty ? [track.artist] : values
    }

    func toggleFollow(_ artist: String) {
        guard ready else { return }
        if snapshot.followedArtists.contains(artist) { snapshot.followedArtists.removeAll { $0 == artist } }
        else { snapshot.followedArtists.append(artist) }
        rebuildIndices()
        scheduleSave()
    }

    func track(_ id: UUID) -> Track? { trackByID[id] }

    func albumTracks(for albumKey: String) -> [Track] { albumByKey[albumKey] ?? [] }

    func tracks(for playlist: Playlist) -> [Track] {
        let hidden = Set(snapshot.hiddenDirectories)
        if hidden.isEmpty {
            return playlist.trackIDs.compactMap { trackByID[$0] }
        }
        return playlist.trackIDs.compactMap { trackByID[$0] }.filter { !hidden.contains($0.sourceDirectory ?? "") }
    }

    func setDirectory(_ directory: String, included: Bool) {
        snapshot.hiddenDirectories.removeAll { $0 == directory }
        if !included { snapshot.hiddenDirectories.append(directory) }
        rebuildIndices()
        scheduleSave()
    }

    func scheduleSave() {
        guard ready else { return }
        saveTask?.cancel()
        saveTask = Task {
            do { try await Task.sleep(for: .milliseconds(400)); await saveNow() }
            catch { return }
        }
    }

    func saveNow() async {
        guard ready else { return }
        let copy = snapshot
        do { try await disk.save(copy) }
        catch { errorMessage = "保存资料库失败：\(error.localizedDescription)" }
    }

    func importFiles(_ urls: [URL], folderID: UUID? = nil, quiet: Bool = false, managed: Bool = false) async {
        guard ready, !importing else { return }
        importing = true
        defer { importing = false; importProgress = "" }

        let existingSnapshotTracks = snapshot.tracks
        let systemOnly = AppPreferences.defaults.bool(forKey: "systemDecoderOnly")

        let outcome = await importer.processImport(
            urls: urls,
            existingTracks: existingSnapshotTracks,
            folderID: folderID,
            managed: managed,
            systemOnly: systemOnly,
            onProgress: { [weak self] text in
                await MainActor.run { self?.importProgress = text }
            }
        )

        if outcome.mutated {
            snapshot.tracks = outcome.tracks
            if !outcome.removedTrackIDs.isEmpty {
                importProgress = ""
                for id in outcome.removedTrackIDs {
                    _ = deleteTrack(id, rebuildAndSave: false)
                }
            }
            rebuildIndices()
            await saveNow()
        }

        if !quiet || !outcome.report.failures.isEmpty {
            importMessage = outcome.report.message
        }
    }

    func scanMusic(quiet: Bool = false) async {
        guard ready, !importing else { return }
        if quiet {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastAutoScanTime < 8 { return }
            lastAutoScanTime = now
        }
        do {
            let files = try await Task.detached(priority: .utility) { [importer] () throws -> [URL] in
                try LibraryPaths.prepare()
                return try await importer.managedFiles()
            }.value
            await importFiles(files, quiet: quiet, managed: true)
        } catch {
            errorMessage = "扫描 Music 文件夹失败：\(error.localizedDescription)"
        }
    }

    func importLyrics(_ url: URL, for id: UUID) async {
        if !(await attachLyrics(url, for: id, manually: true)) {
            errorMessage = "未能解析歌词，请选择 UTF-8 或 UTF-16 编码的 LRC / TTML 文件。"
        }
    }

    @discardableResult private func attachLyrics(_ url: URL, for id: UUID, manually: Bool = false) async -> Bool {
        guard ready, let i = snapshot.tracks.firstIndex(where: { $0.id == id }) else { return false }
        if !manually && snapshot.tracks[i].manualLyrics == true { return false }
        let ext = url.pathExtension.lowercased()
        let name = id.uuidString + "." + ext
        let target = LibraryPaths.lyrics.appending(path: name)
        let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
                      !LyricsParser.parse(text).isEmpty else {
                    return false
                }
                try data.write(to: target, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
        guard ok, let latestIndex = snapshot.tracks.firstIndex(where: { $0.id == id }) else { return false }
        snapshot.tracks[latestIndex].lyricsFilename = name
        snapshot.tracks[latestIndex].manualLyrics = manually
        rebuildIndices()
        scheduleSave()
        return true
    }

    func lyrics(for track: Track) -> [LyricLine] {
        var sidecar: String?
        if let name = track.lyricsFilename,
           let data = try? Data(contentsOf: LibraryPaths.lyrics.appending(path: name)),
           let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
            sidecar = text
        }
        return LyricsParser.preferred(embedded: track.embeddedLyrics, sidecar: sidecar, manual: track.manualLyrics == true)
    }

    func loadLyricsAsync(for track: Track) async -> [LyricLine] {
        let lyricsFilename = track.lyricsFilename
        let embedded = track.embeddedLyrics
        let manual = track.manualLyrics == true
        return await Task.detached(priority: .userInitiated) {
            var sidecar: String?
            if let name = lyricsFilename,
               let data = try? Data(contentsOf: LibraryPaths.lyrics.appending(path: name)),
               let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
                sidecar = text
            }
            return LyricsParser.preferred(embedded: embedded, sidecar: sidecar, manual: manual)
        }.value
    }

    func toggleFavorite(_ id: UUID) {
        guard ready, let i = snapshot.tracks.firstIndex(where: { $0.id == id }) else { return }
        snapshot.tracks[i].isFavorite.toggle()
        rebuildIndices()
        scheduleSave()
    }

    func setFavorite(_ ids: [UUID], value: Bool) {
        guard ready else { return }
        let selected = Set(ids)
        for i in snapshot.tracks.indices where selected.contains(snapshot.tracks[i].id) {
            snapshot.tracks[i].isFavorite = value
        }
        rebuildIndices()
        scheduleSave()
    }

    func createPlaylist(_ name: String, tracks: [UUID] = []) {
        guard ready, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        snapshot.playlists.append(.init(name: name.trimmingCharacters(in: .whitespacesAndNewlines), trackIDs: tracks))
        scheduleSave()
    }

    func updatePlaylist(_ playlist: Playlist) {
        guard ready, let i = snapshot.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        snapshot.playlists[i] = playlist
        scheduleSave()
    }

    func deletePlaylist(_ id: UUID) {
        guard ready else { return }
        snapshot.playlists.removeAll { $0.id == id }
        scheduleSave()
    }

    func restorePlaylist(_ playlist: Playlist) {
        guard ready, !snapshot.playlists.contains(where: { $0.id == playlist.id }) else { return }
        snapshot.playlists.append(playlist)
        scheduleSave()
    }

    func add(_ trackID: UUID, to playlistID: UUID) {
        add([trackID], to: playlistID)
    }

    func add(_ trackIDs: [UUID], to playlistID: UUID) {
        guard ready, let i = snapshot.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        snapshot.playlists[i].trackIDs.append(contentsOf: trackIDs)
        scheduleSave()
    }

    func togglePin(_ id: UUID) {
        guard let i = snapshot.playlists.firstIndex(where: { $0.id == id }) else { return }
        let pin = snapshot.playlists[i].isPinned != true
        let next = (snapshot.playlists.compactMap(\.pinOrder).max() ?? -1) + 1
        snapshot.playlists[i].isPinned = pin
        snapshot.playlists[i].pinOrder = pin ? next : nil
        scheduleSave()
    }

    func reorderPins(_ ids: [UUID]) {
        for (rank, id) in ids.enumerated() {
            if let i = snapshot.playlists.firstIndex(where: { $0.id == id }), snapshot.playlists[i].isPinned == true {
                snapshot.playlists[i].pinOrder = rank
            }
        }
        scheduleSave()
    }

    @discardableResult func deleteTrack(_ id: UUID) -> Bool {
        deleteTrack(id, rebuildAndSave: true)
    }

    @discardableResult private func deleteTrack(_ id: UUID, rebuildAndSave: Bool) -> Bool {
        guard ready, !importing || importProgress.isEmpty, let track = track(id) ?? snapshot.tracks.first(where: { $0.id == id }) else { return false }
        do {
            let source = try LibraryPaths.musicFile(track.filename)
            if FileManager.default.fileExists(atPath: source.path) { try FileManager.default.removeItem(at: source) }
        } catch {
            errorMessage = "无法删除音乐文件，歌曲已保留：\(error.localizedDescription)"
            return false
        }
        snapshot.tracks.removeAll { $0.id == id }
        for i in snapshot.playlists.indices { snapshot.playlists[i].trackIDs.removeAll { $0 == id } }
        if let name = track.artworkFilename, !snapshot.tracks.contains(where: { $0.artworkFilename == name }) {
            ArtworkCache.shared.evict(name)
            try? FileManager.default.removeItem(at: LibraryPaths.artwork.appending(path: name))
        }
        if let name = track.lyricsFilename { try? FileManager.default.removeItem(at: LibraryPaths.lyrics.appending(path: name)) }
        if let name = track.decodedFilename, !snapshot.tracks.contains(where: { $0.decodedFilename == name }) {
            try? FileManager.default.removeItem(at: LibraryPaths.decoded.appending(path: name))
        }
        if rebuildAndSave {
            rebuildIndices()
            scheduleSave()
        }
        return true
    }
}
