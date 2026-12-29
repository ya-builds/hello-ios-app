import Foundation
import UIKit

/// Soft cute bear portrait derived from the app icon artwork, embedded so it
/// is available immediately without any setting or network access.
/// Lives in Shared/ so the app, widget extension and Watch all use
/// this one image instead of each surface drawing its own bear.
/// The PNG has a transparent background so the character can sit directly
/// in the room without a square card behind it.
enum BearPortraitImage {
    static let image: UIImage? = {
        let base64 =
        "iVBORw0KGgoAAAANSUhEUgAAAUQAAAGWCAMAAAA3wgrQAAADAFBMVEX20K275dv2zKvNmXn758jS6c77uK7TpYWu07rQnIHmuJeu" +
        "1sLHmnvOoHz96MzIm4LJp4vN1LizzbWWZE7+89eRW0jYs5K4po/R2cfmyKvEmXvNx7Ly1bnQ49C6lnfNya7NooO6lnjTtJi7l3nF" +
        "m4P84r67lni3m4T18dTrwJ7CmXu6pojHo4bUtprP28PKu6a5nIa6moTCmnzS8NXEnIO6nYH53cLDnILz3MK9l3m3im64o4vL0rvG" +
        "jnDJooXIuaSGVju7uKO8moO3s5zgrY25sprKoH65tJbnxKe5qpa44sigZlOneWPJqY/Mu6KldVvXwaabcli8xK+zzsG8oobhvaLj" +
        "vqL/+uGe1ry2jnK3oH24tKH/+uJ4TDC3i263vKXIoH3PwJ7Sz8F9V0KDTjicembDoH3Zs5PawJ/K477gvp3kuZnkwZ784L5/Uzag" +
        "XE+tjm+3kne/r6LCoH3HraDhwJ3kwaUAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADUW8G3AAABAHRSTlP/AP/+" +
        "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" +
        "gg=="
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }()

    /// Resized copies keyed by their pixel size, so small
    /// surfaces do not redraw the portrait on every render.
    private static let resizedCache = NSCache<NSString, UIImage>()

    /// The portrait pre-resized to fit `targetSize` points.
    ///
    /// Live Activities reject image assets larger than the
    /// presentation they are shown in, and `.resizable()`
    /// does not help: the full bitmap is what gets archived,
    /// so the original portrait rendered as a grey square in
    /// the Dynamic Island compact presentation. Drawing the
    /// copy at the display size (at the highest iPhone pixel
    /// scale, so it stays sharp) keeps the bitmap within the
    /// presentation while showing the same artwork. A target
    /// at least as large as the original returns the original
    /// instead of upscaling it.
    static func image(fitting targetSize: CGSize) -> UIImage? {
        guard let image,
              targetSize.width > 0, targetSize.height > 0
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
        let key = "\(Int(targetPixels.width))x\(Int(targetPixels.height))" as NSString
        if let cached = resizedCache.object(forKey: key) {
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
        // Flip vertically so the portrait is not upside down
        // in the Quartz coordinate system.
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
        resizedCache.setObject(resized, forKey: key)
        return resized
    }
}
