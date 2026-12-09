import ImageIO
import simd
import SwiftUI
import UIKit

enum ArtworkTier: Int, Sendable {
    case thumbnail = 180
    case card = 480
    case full = 1024

    var maxPixelSize: Int { rawValue }
    var cacheSuffix: String {
        switch self {
        case .thumbnail: return "@t"
        case .card: return "@c"
        case .full: return "@f"
        }
    }
}

struct ArtworkColorPalette: Equatable, Sendable {
    var colors: [SIMD3<Float>]

    static let fallback = ArtworkColorPalette(colors: [
        SIMD3<Float>(0.24, 0.28, 0.36),
        SIMD3<Float>(0.11, 0.14, 0.20),
        SIMD3<Float>(0.34, 0.22, 0.28),
        SIMD3<Float>(0.16, 0.24, 0.28)
    ])

    var swiftUIColors: [Color] {
        colors.map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }
    }
}

@MainActor final class ArtworkCache {
    static let shared = ArtworkCache()

    private let imageCache = NSCache<NSString, UIImage>()
    private var inFlightImages: [String: Task<UIImage?, Never>] = [:]
    private var paletteCache: [String: ArtworkColorPalette] = [:]
    private var inFlightPalettes: [String: Task<ArtworkColorPalette, Never>] = [:]

    private init() {
        imageCache.totalCostLimit = 48 * 1024 * 1024
        imageCache.countLimit = 220
    }

    func cachedImage(_ filename: String?, tier: ArtworkTier = .card) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        let key = (filename + tier.cacheSuffix) as NSString
        if let exact = imageCache.object(forKey: key) { return exact }
        if tier != .full, let full = imageCache.object(forKey: (filename + ArtworkTier.full.cacheSuffix) as NSString) {
            return full
        }
        if tier == .thumbnail, let card = imageCache.object(forKey: (filename + ArtworkTier.card.cacheSuffix) as NSString) {
            return card
        }
        return nil
    }

    func image(_ filename: String?) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = cachedImage(filename, tier: .full) { return hit }
        let url = LibraryPaths.artwork.appending(path: filename)
        guard let decoded = Self.decodeDownsampled(url: url, maxPixelSize: ArtworkTier.full.maxPixelSize) else { return nil }
        store(decoded, filename: filename, tier: .full)
        return decoded
    }

    func loadImage(_ filename: String?, tier: ArtworkTier = .card) async -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = cachedImage(filename, tier: tier) { return hit }

        let key = filename + tier.cacheSuffix
        if let existing = inFlightImages[key] {
            return await existing.value
        }

        let url = LibraryPaths.artwork.appending(path: filename)
        let maxPixels = tier.maxPixelSize
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            Self.decodeDownsampled(url: url, maxPixelSize: maxPixels)
        }
        inFlightImages[key] = task
        let result = await task.value
        inFlightImages[key] = nil
        if let result {
            store(result, filename: filename, tier: tier)
        }
        return result
    }

    func cachedPalette(_ filename: String?) -> ArtworkColorPalette? {
        guard let filename, !filename.isEmpty else { return nil }
        return paletteCache[filename]
    }

    func loadPalette(_ filename: String?) async -> ArtworkColorPalette {
        guard let filename, !filename.isEmpty else { return .fallback }
        if let cached = paletteCache[filename] { return cached }
        if let existing = inFlightPalettes[filename] { return await existing.value }

        let url = LibraryPaths.artwork.appending(path: filename)
        let task = Task.detached(priority: .userInitiated) { () -> ArtworkColorPalette in
            Self.extractPalette(url: url)
        }
        inFlightPalettes[filename] = task
        let palette = await task.value
        inFlightPalettes[filename] = nil
        paletteCache[filename] = palette
        return palette
    }

    func evict(_ filename: String) {
        for tier in [ArtworkTier.thumbnail, .card, .full] {
            imageCache.removeObject(forKey: (filename + tier.cacheSuffix) as NSString)
        }
        paletteCache.removeValue(forKey: filename)
    }

    private func store(_ image: UIImage, filename: String, tier: ArtworkTier) {
        let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
        let cost = max(4096, pixels * 4)
        imageCache.setObject(image, forKey: (filename + tier.cacheSuffix) as NSString, cost: cost)
    }

    private nonisolated static func decodeDownsampled(url: URL, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        return image.preparingForDisplay() ?? image
    }

    private nonisolated static func extractPalette(url: URL) -> ArtworkColorPalette {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 32
              ] as CFDictionary) else {
            return .fallback
        }

        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .fallback }

        struct Bucket {
            var count: Int = 0
            var r: Double = 0
            var g: Double = 0
            var b: Double = 0
            var avg: (Double, Double, Double) {
                let n = max(1.0, Double(count))
                return (r / n, g / n, b / n)
            }
            var chroma: Double {
                let c = avg
                return max(c.0, max(c.1, c.2)) - min(c.0, min(c.1, c.2))
            }
        }

        var buckets: [Int: Bucket] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 3] > 200 else { continue }
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            guard lum > 0.05 && lum < 0.94 else { continue }
            let key = (Int(r * 7) << 6) | (Int(g * 7) << 3) | Int(b * 7)
            var bucket = buckets[key] ?? Bucket()
            bucket.count += 1
            bucket.r += r
            bucket.g += g
            bucket.b += b
            buckets[key] = bucket
        }

        let ranked = buckets.values.sorted { lhs, rhs in
            let s1 = sqrt(Double(lhs.count)) * (0.14 + lhs.chroma * 3.4)
            let s2 = sqrt(Double(rhs.count)) * (0.14 + rhs.chroma * 3.4)
            return s1 > s2
        }
        guard let first = ranked.first else { return .fallback }

        var chosen: [(Double, Double, Double)] = [first.avg]
        for candidate in ranked.dropFirst() {
            guard chosen.count < 4 else { break }
            let rgb = candidate.avg
            let minDist = chosen.map { existing in
                abs(existing.0 - rgb.0) + abs(existing.1 - rgb.1) + abs(existing.2 - rgb.2)
            }.min() ?? 0
            if minDist > 0.22 {
                chosen.append(rgb)
            }
        }

        while chosen.count < 4 {
            let base = chosen[chosen.count % max(1, chosen.count)]
            let shift = chosen.count == 1 ? 0.52 : (chosen.count == 2 ? 0.78 : 0.36)
            chosen.append((base.0 * shift, base.1 * shift, base.2 * shift))
        }

        // Shape into lush Apple Music dark-player atmospheric tones:
        // [0] luminous highlight, [1] deep anchor base, [2] rich mid accent, [3] secondary shadow tint.
        let targets: [(satBoost: CGFloat, maxSat: CGFloat, minBri: CGFloat, maxBri: CGFloat)] = [
            (1.38, 0.88, 0.42, 0.68),
            (1.18, 0.78, 0.14, 0.28),
            (1.42, 0.90, 0.34, 0.58),
            (1.22, 0.82, 0.20, 0.38)
        ]

        let shaped: [SIMD3<Float>] = zip(chosen, targets).map { rgb, target in
            let ui = UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            ui.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            let boostedS = min(target.maxSat, max(s * target.satBoost, s > 0.04 ? 0.24 : 0.08))
            let clampedV = min(target.maxBri, max(target.minBri, v * 0.85 + target.minBri * 0.35))
            let out = UIColor(hue: h, saturation: boostedS, brightness: clampedV, alpha: 1)
            var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0
            out.getRed(&rr, green: &gg, blue: &bb, alpha: &a)
            return SIMD3<Float>(Float(rr), Float(gg), Float(bb))
        }

        return ArtworkColorPalette(colors: shaped)
    }
}
