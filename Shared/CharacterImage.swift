import Foundation
import ImageIO
import UIKit

/// The one artwork of every character, in the bear's
/// taste, shared by the app, the home/lock-screen
/// widgets, Live Activities and Watch so a character
/// looks the same everywhere. The bear keeps its
/// existing portrait (`BearPortraitImage`); every
/// other character is the WebP file named after its
/// catalog id in Shared/CharacterImages, checked in as
/// .b64 text and decoded into each target's bundle by
/// the "Decode character images" build script. A
/// missing file returns nil and the caller falls
/// back to the drawn figure, so a character never
/// disappears.
///
/// Only what is in use stays in memory: a small
/// display decodes a small image directly (ImageIO
/// thumbnail), so the 512px original never enters
/// memory for the settings/selection grids, and the
/// original is kept for one character at a time (the
/// selected one on the main screen). The cache has a
/// cost limit, and `discardImages(except:)` drops
/// everything but the selected character's original
/// when the selection sheet closes.
enum CharacterImage {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // All 92 selection thumbnails at 54pt (162px,
        // about 0.1MB each) fit in about 10MB; the
        // limit leaves room for those plus the selected
        // character's larger variants, and nothing like
        // the 91MB the originals used to take.
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 160
        return cache
    }()

    /// Keys handed to the cache, so closing the
    /// selection sheet can drop everything except the
    /// selected character. NSCache may already have
    /// evicted some; removing those is a no-op.
    private static var cachedKeys: Set<String> = []
    /// The one character whose original is kept.
    private static var originalID: String?
    private static let lock = NSLock()

    /// The original artwork. Kept for one character at
    /// a time: loading another character's original
    /// drops the previous one.
    static func image(id: String) -> UIImage? {
        let key = "\(id)|original"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        guard let source = imageSource(id: id),
              let cgImage = CGImageSourceCreateImageAtIndex(
                source, 0, nil)
        else { return nil }
        let image = UIImage(cgImage: cgImage, scale: 3,
                            orientation: .up)
        store(image, key: key, isOriginal: true)
        return image
    }

    /// Decoded at the display size from the start:
    /// ImageIO makes the thumbnail without the original
    /// bitmap ever entering memory. A target at least
    /// as large as the original returns the original
    /// (kept for one character at a time) instead of
    /// upscaling it. Pre-sizing also keeps Live
    /// Activities from rendering a grey square, which
    /// they do for bitmaps larger than the presentation.
    static func image(id: String,
                      fitting targetSize: CGSize) -> UIImage? {
        let pixelScale: CGFloat = 3
        let maxPixelSize = Int(
            (max(targetSize.width, targetSize.height)
                * pixelScale).rounded())
        guard maxPixelSize > 0 else { return image(id: id) }
        let key = "\(id)|\(maxPixelSize)"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        guard let source = imageSource(id: id) else { return nil }
        if let originalMax = originalMaxPixelSize(source),
           maxPixelSize >= originalMax {
            return image(id: id)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: cgImage, scale: pixelScale,
                            orientation: .up)
        store(image, key: key, isOriginal: false)
        return image
    }

    /// Drops every cached image except the selected
    /// character's original, so after the selection
    /// sheet closes only what the main screen uses
    /// stays in memory.
    static func discardImages(except selectedID: String) {
        let keep = "\(selectedID)|original"
        lock.lock()
        for key in cachedKeys where key != keep {
            cache.removeObject(forKey: key as NSString)
        }
        cachedKeys = cachedKeys.contains(keep) ? [keep] : []
        if originalID != selectedID { originalID = nil }
        lock.unlock()
    }

    private static func store(_ image: UIImage, key: String,
                              isOriginal: Bool) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height }
            ?? Int(image.size.width * image.scale
                   * image.size.height * image.scale) * 4
        lock.lock()
        if isOriginal, let previous = originalID,
           previous != key {
            let previousKey = "\(previous)|original"
            cache.removeObject(forKey: previousKey as NSString)
            cachedKeys.remove(previousKey)
        }
        if isOriginal {
            originalID = String(key.dropLast("|original".count))
        }
        cachedKeys.insert(key)
        lock.unlock()
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private static func imageSource(id: String) -> CGImageSource? {
        if id == "bear" {
            guard let data = BearPortraitImage.data else { return nil }
            return CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let url = Bundle.main.url(
            forResource: id, withExtension: "webp")
        else { return nil }
        return CGImageSourceCreateWithURL(url as CFURL, nil)
    }

    private static func originalMaxPixelSize(
        _ source: CGImageSource) -> Int? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(
            source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return max(width, height)
    }
}
