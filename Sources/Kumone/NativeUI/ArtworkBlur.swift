// `ArtworkBlur` — a heavily blurred, saturated copy of a cover for page
// backdrops (the SwiftUI `.blur(radius:)` + `.saturation()` over a
// `CachedAsyncImage`). Rendered once per URL off the main thread with Core
// Image instead of a live layer filter, so the backdrop costs nothing per
// frame; results are kept in a small memory cache.
import CoreImage
import Foundation

enum ArtworkBlur {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    nonisolated(unsafe) private static let cache = NSCache<NSString, CGImage>()

    static func cached(for url: URL) -> CGImage? {
        cache.object(forKey: url.absoluteString as NSString)
    }

    /// The cover at `url`, blurred by `radius` points of a `pointSize`-wide
    /// rendition (the SwiftUI view blurred the image at its displayed size).
    static func image(for url: URL, radius: CGFloat = 80, saturation: CGFloat = 1.4,
                      pointSize: CGFloat = 600) async -> CGImage? {
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = await ImageCache.shared.image(for: url)?.cgImageRef else { return nil }
        let rendered = await Task.detached(priority: .utility) {
            render(source, radius: radius, saturation: saturation, pointSize: pointSize)
        }.value
        if let rendered { cache.setObject(rendered, forKey: key) }
        return rendered
    }

    private static func render(_ source: CGImage, radius: CGFloat, saturation: CGFloat,
                               pointSize: CGFloat) -> CGImage? {
        // Blur a small copy: the result is soft either way, and the radius
        // scales with it.
        let working: CGFloat = 160
        let input = CIImage(cgImage: source)
        let scale = working / max(input.extent.width, 1)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = small.extent
        let saturated = small.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: saturation,
        ])
        let blurred = saturated.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(radius * working / pointSize))
            .cropped(to: extent)
        return context.createCGImage(blurred, from: extent)
    }
}
