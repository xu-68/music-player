import Foundation

public struct DailyMix: Codable, Sendable {
    public enum Event: Sendable { case listened, finished, skipped }
    private struct Taste: Codable, Sendable {
        var positive = 0.0
        var negative = 0.0
        var updated: Date
        var lastListen: Date?
        var periods: [Int: Double]?

        func decay(at date: Date) -> Double {
            pow(0.5, max(0, date.timeIntervalSince(updated)) / (45 * 86400))
        }
    }
    private var taste: [UUID: Taste] = [:]
    private var days: [Int: [UUID]] = [:]
    public init() {}

    // Use civil dates so a DST change does not shift the local 04:00 boundary.
    public static func day(at date: Date, calendar: Calendar = .current) -> Int {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let ordinal = civil.ordinality(of: .day, in: .era, for: date)!
        return ordinal - (civil.component(.hour, from: date) < 4 ? 1 : 0)
    }

    public mutating func record(_ event: Event, id: UUID, at date: Date = Date()) {
        var item = taste[id] ?? Taste(updated: date)
        let factor = item.decay(at: date)
        item.positive *= factor
        item.negative *= factor
        item.updated = date
        switch event {
        case .skipped: item.negative += 1
        case .listened: item.positive += 0.5; item.lastListen = date
        case .finished: item.positive += 1; item.lastListen = date
        }
        var periods = (item.periods ?? [:]).mapValues { $0 * factor }
        let period = Calendar.current.component(.hour, from: date) / 6
        switch event {
        case .listened: periods[period, default: 0] += 0.5
        case .finished: periods[period, default: 0] += 1
        case .skipped: periods[period, default: 0] -= 1
        }
        item.periods = periods
        taste[id] = item
    }

    public mutating func picks(from tracks: [Track], followed: [String], at now: Date = Date(),
                               calendar: Calendar = .current) -> [UUID] {
        let day = Self.day(at: now, calendar: calendar)
        let available = Set(tracks.map(\.id))
        days = days.filter { $0.key >= day - 3 && $0.key <= day }
        var result = (days[day] ?? []).filter { available.contains($0) }
        let limit = min(10, available.count)
        guard result.count < limit else { days[day] = result; return result }

        var recent: [UUID: Int] = [:]
        for offset in 1...3 {
            for id in days[day - offset] ?? [] where recent[id] == nil { recent[id] = offset }
        }
        var chosen = Set(result)
        var artists = Set<String>()
        let normalize: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let follows = Set(followed.map(normalize))
        let period = calendar.component(.hour, from: now) / 6
        var artistTaste: [String: Double] = [:]
        for track in tracks where taste[track.id] != nil {
            guard let history = taste[track.id] else { continue }
            let key = normalize(track.artist.components(separatedBy: ",").first ?? "")
            if !key.isEmpty { artistTaste[key, default: 0] += (history.positive - history.negative) * history.decay(at: now) }
        }
        var ranked: [(id: UUID, artist: String, score: Double)] = []
        for track in tracks {
            let credits = track.artist.components(separatedBy: ",").map(normalize)
            let artist = credits.first ?? ""
            if chosen.contains(track.id) { artists.insert(artist); continue }
            let item = taste[track.id]
            let decay = item?.decay(at: now) ?? 1
            let plays = (item?.positive ?? 0) * decay
            let skips = (item?.negative ?? 0) * decay
            let preference = plays / (plays + 2)
            let favorite = track.isFavorite ? 1.0 : (credits.contains(where: follows.contains) ? 0.8 : 0)
            let age = max(0, now.timeIntervalSince(track.addedAt) / 86400)
            let rediscovery = item?.lastListen.map { min(1, max(0, now.timeIntervalSince($0) / (30 * 86400))) } ?? min(1, age / 60)
            let freshness = max(0, 1 - age / 21)
            let score = 0.30 * preference + 0.25 * favorite + 0.20 * rediscovery
                + 0.15 * freshness + 0.10 * Double.random(in: 0..<1)
            let affinity = max(0, artistTaste[artist] ?? 0)
            let timeTaste = (item?.periods?[period] ?? 0) * decay
            let context = 0.09 * timeTaste / (abs(timeTaste) + 2)
            let discovery = 0.08 * affinity / (affinity + 3) / (1 + plays)
            let penalty = 0.45 * skips / (skips + 1)
            ranked.append((track.id, artist, score + context + discovery - penalty))
        }
        ranked.sort {
            let a = recent[$0.id] ?? 4, b = recent[$1.id] ?? 4
            return a == b ? $0.score > $1.score : a > b
        }
        // Exhaust fresh tracks before relaxing the three-day exclusion.
        for allowRecent in [false, true] {
            for allowRepeatArtist in [false, true] {
                for candidate in ranked {
                    if result.count == limit { break }
                    guard (recent[candidate.id] != nil) == allowRecent,
                          allowRepeatArtist || !artists.contains(candidate.artist),
                          chosen.insert(candidate.id).inserted else { continue }
                    artists.insert(candidate.artist)
                    result.append(candidate.id)
                }
            }
        }
        days[day] = result
        return result
    }
}
