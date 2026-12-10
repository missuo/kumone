import CoreGraphics
import CoreImage
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The picture a shared comment becomes: the comment as a quote over the
/// song's artwork colours, who wrote it, and the song it was left on. Drawn
/// with Core Graphics into a bitmap whose height is a whole number of points
/// and whose every pixel row is painted, so the picture never ends in a
/// pale line (0.3.38).
enum CommentShareCard {
    static let width: CGFloat = 360

    struct Content {
        let track: Track
        let comment: SongComment
        let artwork: PlatformImage?
        let avatar: PlatformImage?
        /// The artwork's two colours (`ArtworkColors`), top-leading to bottom-trailing.
        let gradient: (CGColor, CGColor)
    }

    // Metrics of the SwiftUI card this replaces.
    private static let inset: CGFloat = 28
    private static let topPadding: CGFloat = 30
    private static let bottomPadding: CGFloat = 22
    private static var contentWidth: CGFloat { width - inset * 2 }

    /// Renders the card at `scale` pixels per point.
    static func render(_ content: Content, scale: CGFloat = 3) -> CGImage? {
        let layout = Layout(content)
        let size = CGSize(width: width, height: layout.height)
        let pixelWidth = Int((size.width * scale).rounded(.up))
        let pixelHeight = Int((size.height * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let pixelRect = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        drawBackdrop(content, in: context, pixelRect: pixelRect, scale: scale)

        // Top-left origin in points from here on, as the layout is written.
        context.scaleBy(x: CGFloat(pixelWidth) / size.width, y: CGFloat(pixelHeight) / size.height)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        withTextDrawing(in: context) {
            layout.draw(in: context, scale: scale)
        }
        return context.makeImage()
    }

    /// `render` as a platform image (1 point = `scale` pixels).
    static func renderImage(_ content: Content, scale: CGFloat = 3) -> PlatformImage? {
        guard let cgImage = render(content, scale: scale) else { return nil }
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale,
                                                      height: CGFloat(cgImage.height) / scale))
        #else
        return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        #endif
    }

    // MARK: Backdrop

    /// Gradient, the cover washed out behind it, and a darkening toward the
    /// bottom; painted in pixels over the whole bitmap, edge to edge.
    private static func drawBackdrop(_ content: Content, in context: CGContext, pixelRect: CGRect, scale: CGFloat) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // Opaque first, so no row is ever left uncovered.
        context.setFillColor(content.gradient.1)
        context.fill(pixelRect)
        if let gradient = CGGradient(colorsSpace: space, colors: [content.gradient.0, content.gradient.1] as CFArray,
                                     locations: [0, 1]) {
            // Top-leading to bottom-trailing (bitmap origin is bottom-left).
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: pixelRect.maxY),
                                       end: CGPoint(x: pixelRect.maxX, y: 0),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        if let artwork = content.artwork?.cgImageRef, let wash = blurredFill(artwork, size: pixelRect.size,
                                                                              radius: 60 * scale) {
            context.saveGState()
            context.setAlpha(0.45)
            context.draw(wash, in: pixelRect)
            context.restoreGState()
        }
        let shade = [CGColor(gray: 0, alpha: 0.12), CGColor(gray: 0, alpha: 0.5)]
        if let gradient = CGGradient(colorsSpace: space, colors: shade as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: pixelRect.maxY), end: .zero,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// The image aspect-filled to `size` (pixels) and blurred, edges kept solid.
    private static func blurredFill(_ image: CGImage, size: CGSize, radius: CGFloat) -> CGImage? {
        let source = CIImage(cgImage: image)
        let fill = max(size.width / source.extent.width, size.height / source.extent.height)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: fill, y: fill))
        let offsetX = (scaled.extent.width - size.width) / 2
        let offsetY = (scaled.extent.height - size.height) / 2
        let placed = scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.minX - offsetX,
                                                              y: -scaled.extent.minY - offsetY))
        let target = CGRect(origin: .zero, size: size)
        let blurred = placed.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(radius) / 2)
            .cropped(to: target)
        return ciContext.createCGImage(blurred, from: target)
    }

    // MARK: Layout

    private struct Layout {
        let content: Content
        let quoteFont: PlatformFont
        let bodyText: NSAttributedString
        let bodyHeight: CGFloat
        let nameText: NSAttributedString
        let likesText: NSAttributedString?
        let titleText: NSAttributedString
        let titleHeight: CGFloat
        let artistText: NSAttributedString?
        let artistHeight: CGFloat
        let dateText: NSAttributedString?
        let brandText: NSAttributedString
        let footerHeight: CGFloat

        static let quoteHeight: CGFloat = 40
        static let avatarSize: CGFloat = 30
        static let artSize: CGFloat = 56
        static let panelPadding: CGFloat = 12

        init(_ content: Content) {
            self.content = content
            quoteFont = Self.serifFont(size: 64)
            let body = NSMutableParagraphStyle()
            body.lineSpacing = 7
            bodyText = NSAttributedString(string: content.comment.content, attributes: [
                .font: PlatformFont.systemFont(ofSize: 20, weight: .medium),
                .foregroundColor: Self.white(1),
                .paragraphStyle: body,
            ])
            bodyHeight = Self.height(of: bodyText, width: CommentShareCard.contentWidth)

            let name = content.comment.nickname.isEmpty ? String(localized: "匿名用户") : content.comment.nickname
            nameText = NSAttributedString(string: name, attributes: Self.line(.systemFont(ofSize: 14, weight: .semibold),
                                                                               Self.white(0.88)))
            likesText = content.comment.likedCount > 0
                ? NSAttributedString(string: Formatters.playCount(content.comment.likedCount),
                                     attributes: Self.line(.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                                                           Self.white(0.6)))
                : nil

            let title = NSMutableParagraphStyle()
            title.lineBreakMode = .byWordWrapping
            titleText = NSAttributedString(string: content.track.name, attributes: [
                .font: PlatformFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: Self.white(1),
                .paragraphStyle: title,
            ])
            let titleFont = PlatformFont.systemFont(ofSize: 16, weight: .semibold)
            let twoLines = ceil(Self.lineHeight(titleFont) * 2) + 1
            titleHeight = min(Self.height(of: titleText, width: Self.textWidth), twoLines)
            if content.track.artistNames.isEmpty {
                artistText = nil
                artistHeight = 0
            } else {
                let artist = NSAttributedString(string: content.track.artistNames,
                                                attributes: Self.line(.systemFont(ofSize: 13), Self.white(0.65)))
                artistText = artist
                artistHeight = ceil(Self.lineHeight(.systemFont(ofSize: 13)))
            }

            let footerFont = PlatformFont.systemFont(ofSize: 11, weight: .medium)
            dateText = content.comment.time.map {
                NSAttributedString(string: $0.formatted(.dateTime.year().month().day()),
                                   attributes: Self.line(footerFont, Self.white(0.42)))
            }
            brandText = NSAttributedString(string: "Kumone", attributes: Self.line(footerFont, Self.white(0.42)))
            footerHeight = ceil(Self.lineHeight(footerFont))
        }

        static var textWidth: CGFloat { CommentShareCard.contentWidth - panelPadding * 2 - artSize - 12 }

        var textBlockHeight: CGFloat {
            titleHeight + (artistText == nil ? 0 : 4 + artistHeight)
        }

        var panelHeight: CGFloat { Self.panelPadding * 2 + max(Self.artSize, textBlockHeight) }

        var bodyTop: CGFloat { CommentShareCard.topPadding + Self.quoteHeight + 10 }
        var commenterTop: CGFloat { bodyTop + bodyHeight + 22 }
        var panelTop: CGFloat { commenterTop + Self.avatarSize + 30 }
        var footerTop: CGFloat { panelTop + panelHeight + 18 }

        /// A whole number of points, so no pixel row is partly covered.
        var height: CGFloat { (footerTop + footerHeight + CommentShareCard.bottomPadding).rounded(.up) }

        func draw(in context: CGContext, scale: CGFloat) {
            let left = CommentShareCard.inset
            let right = CommentShareCard.width - CommentShareCard.inset

            // The opening quote mark, its line box top-aligned in a 40pt frame.
            NSAttributedString(string: "\u{201C}", attributes: Self.line(quoteFont, Self.white(0.32)))
                .draw(at: CGPoint(x: left, y: CommentShareCard.topPadding))

            bodyText.draw(with: CGRect(x: left, y: bodyTop, width: CommentShareCard.contentWidth, height: bodyHeight + 2),
                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)

            drawCommenter(in: context, top: commenterTop, left: left, right: right)
            drawSongPanel(in: context, top: panelTop, left: left, scale: scale)
            drawFooter(top: footerTop, left: left, right: right)
        }

        private func drawCommenter(in context: CGContext, top: CGFloat, left: CGFloat, right: CGFloat) {
            let size = Self.avatarSize
            let avatarRect = CGRect(x: left, y: top, width: size, height: size)
            context.saveGState()
            context.addEllipse(in: avatarRect)
            context.clip()
            if let avatar = content.avatar {
                Self.drawAspectFill(avatar, in: avatarRect)
            } else {
                context.setFillColor(CGColor(gray: 1, alpha: 0.18))
                context.fill(avatarRect)
                Self.drawSymbol("person.fill", pointSize: 13, weight: .regular, alpha: 0.6, centeredIn: avatarRect)
            }
            context.restoreGState()
            // strokeBorder: the 1pt line sits inside the circle.
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.25))
            context.setLineWidth(1)
            context.strokeEllipse(in: avatarRect.insetBy(dx: 0.5, dy: 0.5))

            var trailing = right
            if let likesText {
                let likesSize = likesText.size()
                let iconSize = Self.symbolSize("hand.thumbsup.fill", pointSize: 12, weight: .medium)
                let width = iconSize.width + 4 + likesSize.width
                let x = right - width
                let midY = top + size / 2
                Self.drawSymbol("hand.thumbsup.fill", pointSize: 12, weight: .medium, alpha: 0.6,
                                centeredIn: CGRect(x: x, y: midY - iconSize.height / 2,
                                                   width: iconSize.width, height: iconSize.height))
                likesText.draw(at: CGPoint(x: x + iconSize.width + 4, y: midY - likesSize.height / 2))
                trailing = x - 8
            }
            let nameX = left + size + 10
            let nameHeight = ceil(nameText.size().height)
            nameText.draw(with: CGRect(x: nameX, y: top + (size - nameHeight) / 2,
                                       width: max(0, trailing - nameX), height: nameHeight),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }

        private func drawSongPanel(in context: CGContext, top: CGFloat, left: CGFloat, scale: CGFloat) {
            let panel = CGRect(x: left, y: top, width: CommentShareCard.contentWidth, height: panelHeight)
            let panelPath = Self.roundedPath(panel, radius: 16)
            context.addPath(panelPath)
            context.setFillColor(CGColor(gray: 1, alpha: 0.1))
            context.fillPath()
            context.addPath(Self.roundedPath(panel.insetBy(dx: 0.25, dy: 0.25), radius: 15.75))
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
            context.setLineWidth(0.5)
            context.strokePath()

            let art = CGRect(x: panel.minX + Self.panelPadding, y: panel.midY - Self.artSize / 2,
                             width: Self.artSize, height: Self.artSize)
            let artPath = Self.roundedPath(art, radius: 10)
            // Shadow: offsets are in device pixels, which run bottom-up.
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -2 * scale), blur: 6 * scale,
                              color: CGColor(gray: 0, alpha: 0.25))
            context.addPath(artPath)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(artPath)
            context.clip()
            if let artwork = content.artwork {
                Self.drawAspectFill(artwork, in: art)
            } else {
                context.setFillColor(CGColor(gray: 0.2, alpha: 1))
                context.fill(art)
                context.setFillColor(CGColor(gray: 1, alpha: 0.12))
                context.fill(art)
                Self.drawSymbol("music.note", pointSize: 20, weight: .light, alpha: 0.5, centeredIn: art)
            }
            context.restoreGState()

            let textX = art.maxX + 12
            let textTop = panel.midY - textBlockHeight / 2
            titleText.draw(with: CGRect(x: textX, y: textTop, width: Self.textWidth, height: titleHeight),
                           options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            if let artistText {
                artistText.draw(with: CGRect(x: textX, y: textTop + titleHeight + 4, width: Self.textWidth,
                                             height: artistHeight),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
        }

        private func drawFooter(top: CGFloat, left: CGFloat, right: CGFloat) {
            dateText?.draw(at: CGPoint(x: left, y: top))
            let brandSize = brandText.size()
            let iconSize = Self.symbolSize("music.note", pointSize: 11, weight: .medium)
            let brandX = right - brandSize.width
            brandText.draw(at: CGPoint(x: brandX, y: top))
            Self.drawSymbol("music.note", pointSize: 11, weight: .medium, alpha: 0.42,
                            centeredIn: CGRect(x: brandX - 4 - iconSize.width, y: top + (footerHeight - iconSize.height) / 2,
                                               width: iconSize.width, height: iconSize.height))
        }

        // MARK: Helpers

        static func white(_ alpha: CGFloat) -> PlatformColor { PlatformColor(white: 1, alpha: alpha) }

        static func line(_ font: PlatformFont, _ color: PlatformColor) -> [NSAttributedString.Key: Any] {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            return [.font: font, .foregroundColor: color, .paragraphStyle: style]
        }

        static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
            ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        }

        static func lineHeight(_ font: PlatformFont) -> CGFloat {
            #if os(macOS)
            return font.ascender - font.descender + font.leading
            #else
            return font.lineHeight
            #endif
        }

        static func serifFont(size: CGFloat) -> PlatformFont {
            let base = PlatformFont.systemFont(ofSize: size, weight: .bold)
            #if os(macOS)
            if let descriptor = base.fontDescriptor.withDesign(.serif), let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
            #else
            if let descriptor = base.fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: descriptor, size: size)
            }
            #endif
            return base
        }

        static func roundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
            CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        static func drawAspectFill(_ image: PlatformImage, in rect: CGRect) {
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            let fill = max(rect.width / size.width, rect.height / size.height)
            let drawn = CGSize(width: size.width * fill, height: size.height * fill)
            let target = CGRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
                                width: drawn.width, height: drawn.height)
            #if os(macOS)
            image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            #else
            image.draw(in: target)
            #endif
        }

        static func symbol(_ name: String, pointSize: CGFloat, weight: PlatformFont.Weight,
                           alpha: CGFloat) -> PlatformImage? {
            #if os(macOS)
            let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
                .applying(NSImage.SymbolConfiguration(paletteColors: [white(alpha)]))
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            #else
            return PlatformImage.symbol(name, pointSize: pointSize, weight: weight)?
                .withTintColor(white(alpha), renderingMode: .alwaysOriginal)
            #endif
        }

        static func symbolSize(_ name: String, pointSize: CGFloat, weight: PlatformFont.Weight) -> CGSize {
            symbol(name, pointSize: pointSize, weight: weight, alpha: 1)?.size ?? CGSize(width: pointSize, height: pointSize)
        }

        static func drawSymbol(_ name: String, pointSize: CGFloat, weight: PlatformFont.Weight, alpha: CGFloat,
                               centeredIn rect: CGRect) {
            guard let image = symbol(name, pointSize: pointSize, weight: weight, alpha: alpha) else { return }
            let size = image.size
            let target = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                width: size.width, height: size.height)
            #if os(macOS)
            image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            #else
            image.draw(in: target)
            #endif
        }
    }

    /// Makes `context` (already flipped to a top-left origin) the current
    /// drawing context for attributed strings and platform images.
    private static func withTextDrawing(in context: CGContext, _ body: () -> Void) {
        #if os(macOS)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        body()
        NSGraphicsContext.current = previous
        #else
        UIGraphicsPushContext(context)
        body()
        UIGraphicsPopContext()
        #endif
    }
}

extension CommentShareCard.Content {
    /// Loads the artwork and avatar the card shows, then its colours.
    @MainActor
    static func load(track: Track, comment: SongComment) async -> CommentShareCard.Content {
        let artworkURL = track.album.picUrl?.resizedImageURL(300)
        let avatarURL = comment.avatarURL?.resizedImageURL(120)
        async let artworkImage: PlatformImage? = { () async -> PlatformImage? in
            guard let artworkURL else { return nil }
            return await ImageCache.shared.image(for: artworkURL)
        }()
        async let avatarImage: PlatformImage? = { () async -> PlatformImage? in
            guard let avatarURL else { return nil }
            return await ImageCache.shared.image(for: avatarURL)
        }()
        let (artwork, avatar) = await (artworkImage, avatarImage)
        let colors = artwork.map { ArtworkPalette.extract(from: $0, cacheKey: track.album.picUrl ?? "") } ?? .fallback
        return CommentShareCard.Content(track: track, comment: comment, artwork: artwork, avatar: avatar,
                                        gradient: colors.cgColors)
    }
}
