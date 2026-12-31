import Foundation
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
enum CharacterImage {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(id: String) -> UIImage? {
        if id == "bear" { return BearPortraitImage.image }
        if let cached = cache.object(forKey: id as NSString) {
            return cached
        }
        guard let url = Bundle.main.url(
            forResource: id, withExtension: "webp"),
            let data = try? Data(contentsOf: url),
            let image = UIImage(data: data)
        else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }

    /// Pre-resized to the display size: Live Activities
    /// reject image assets larger than the presentation
    /// they are shown in, and `.resizable()` does not
    /// help, so the full bitmap renders as a grey
    /// square there. Drawing the copy at the display
    /// size (at the highest iPhone pixel scale, so it
    /// stays sharp) keeps the bitmap within the
    /// presentation while showing the same artwork. A
    /// target at least as large as the original returns
    /// the original instead of upscaling it.
    static func image(id: String,
                      fitting targetSize: CGSize) -> UIImage? {
        guard let image = image(id: id) else { return nil }
        return resized(image, cacheKey: id, fitting: targetSize)
    }

    static func resized(_ image: UIImage, cacheKey: String,
                        fitting targetSize: CGSize) -> UIImage? {
        guard targetSize.width > 0, targetSize.height > 0
        else { return image }
        let pixelScale: CGFloat = 3
        let targetPixels = CGSize(
            width: (targetSize.width * pixelScale).rounded(),
            height: (targetSize.height * pixelScale).rounded())
        let originalPixels = CGSize(
            width: image.size.width * image.scale,
            height: image.size.height * image.scale)
        guard targetPixels.width < originalPixels.width,
              targetPixels.height < originalPixels.height
        else { return image }
        let key = "\(cacheKey)-\(Int(targetPixels.width))"
            + "x\(Int(targetPixels.height))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        // CoreGraphics instead of UIGraphicsImageRenderer:
        // this file is shared with the Watch targets, where
        // UIGraphicsImageRenderer is unavailable.
        guard let cgImage = image.cgImage,
              let context = CGContext(
                data: nil,
                width: Int(targetPixels.width),
                height: Int(targetPixels.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        // Aspect-fit, centred, matching the scaledToFit
        // the views apply to the original.
        let scale = min(targetPixels.width / originalPixels.width,
                        targetPixels.height / originalPixels.height)
        let fitted = CGSize(width: originalPixels.width * scale,
                            height: originalPixels.height * scale)
        // Flip vertically so the artwork is not upside
        // down in the Quartz coordinate system.
        context.translateBy(x: 0, y: targetPixels.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: CGRect(
            x: (targetPixels.width - fitted.width) / 2,
            y: (targetPixels.height - fitted.height) / 2,
            width: fitted.width, height: fitted.height))
        guard let resizedCGImage = context.makeImage() else {
            return image
        }
        let resized = UIImage(cgImage: resizedCGImage,
                              scale: pixelScale,
                              orientation: .up)
        cache.setObject(resized, forKey: key)
        return resized
    }
}
