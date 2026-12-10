import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Builds the Core Text attributed string that carries the ruby annotations.
enum RubyAttributedString {
    struct Style {
        var size: CGFloat
        var weight: PlatformFont.Weight
        var color: PlatformColor
        var rubyColor: PlatformColor
        var rubyScale: CGFloat
        var alignment: NSTextAlignment
        var rounded: Bool
    }

    /// `alphas` carries one opacity per character of the base text, for the
    /// karaoke wipe. A reading follows the dimmest character it sits over, so
    /// it never lights up ahead of the kanji it belongs to.
    static func make(
        _ segments: [RubySegment], style: Style, alphas: [Double]? = nil
    ) -> NSAttributedString {
        let baseFont = font(style.size, style.weight, style.rounded)
        let rubyFont = font(style.size * style.rubyScale, .medium, style.rounded)

        // The framesetter measures the ruby: an annotated line reports a
        // taller box than the same text without it, and a wrapped line leaves
        // room for the ruby of the line below. Adding headroom on top of that
        // just leaves a dead band above the text.
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.alignment

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: style.color,
            .paragraphStyle: paragraph,
        ]

        let output = NSMutableAttributedString()
        var cursor = 0
        for segment in segments {
            let start = cursor
            cursor += segment.text.count
            let span = alphas.map { a in (start..<cursor).map { $0 < a.count ? a[$0] : 1 } }

            guard let ruby = segment.ruby, !ruby.isEmpty else {
                output.append(tinted(segment.text, baseAttributes, span, style.color))
                continue
            }
            // An annotated run has to stay a *single* attribute run. Core Text
            // draws the annotation once per run, so colouring 気 and 分
            // separately as the wipe passes between them repeats きぶん over
            // each of them and prises the pair apart. The run fades as a whole
            // instead, on the mean of the characters it covers.
            let level = span.map { $0.reduce(0, +) / Double(max($0.count, 1)) } ?? 1

            // `.auto` alignment spreads the reading evenly across its base,
            // which at lyric sizes reads as loose tracking: あなた over 貴方
            // comes out あ な た. Centring keeps it together.
            //
            // A reading too wide for its base still has to go somewhere, and
            // overhanging the neighbouring kana is what Japanese typesetting
            // does. Scaling it down to fit instead would keep every line at its
            // unannotated width, but the reading size would then swing with the
            // ratio: なみだ over 涙 would render two thirds the size of あじ
            // over 味, in the same line. Ruby is set at one size.
            let annotation = CTRubyAnnotationCreateWithAttributes(
                .center, .auto, .before, ruby as CFString,
                [
                    kCTFontAttributeName: rubyFont,
                    kCTForegroundColorAttributeName: style.rubyColor.faded(to: level),
                ] as CFDictionary
            )
            var attributes = baseAttributes
            attributes[.foregroundColor] = style.color.faded(to: level)
            attributes[NSAttributedString.Key(kCTRubyAnnotationAttributeName as String)] = annotation
            output.append(NSAttributedString(string: segment.text, attributes: attributes))
        }
        return output
    }

    /// Unannotated text can be coloured character by character; splitting the
    /// run there costs nothing.
    private static func tinted(
        _ text: String, _ attributes: [NSAttributedString.Key: Any],
        _ alphas: [Double]?, _ color: PlatformColor
    ) -> NSAttributedString {
        let piece = NSMutableAttributedString(string: text, attributes: attributes)
        guard let alphas else { return piece }
        var location = 0
        for (index, character) in text.enumerated() {
            let length = (String(character) as NSString).length
            if index < alphas.count {
                piece.addAttribute(.foregroundColor, value: color.faded(to: alphas[index]),
                                   range: NSRange(location: location, length: length))
            }
            location += length
        }
        return piece
    }

    private static func font(
        _ size: CGFloat, _ weight: PlatformFont.Weight, _ rounded: Bool
    ) -> PlatformFont {
        let base = PlatformFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        #if os(macOS)
        return PlatformFont(descriptor: descriptor, size: size) ?? base
        #else
        return PlatformFont(descriptor: descriptor, size: size)
        #endif
    }

    /// Size the text needs when laid out no wider than `width`.
    static func fittedSize(_ string: NSAttributedString, width: CGFloat) -> CGSize {
        guard width > 0, string.length > 0 else { return .zero }
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        return CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRangeMake(0, 0), nil,
            CGSize(width: width, height: .greatestFiniteMagnitude), nil
        )
    }

    /// Draws into a context whose origin is already bottom-left.
    ///
    /// The path is pinned to the top of `rect` and allowed to run past its
    /// bottom, because Core Text keeps whole lines or none: a rect a point too
    /// short for the text drops the line entirely instead of clipping it, and
    /// an empty line is a far worse answer than a trimmed one.
    static func draw(_ string: NSAttributedString, in rect: CGRect, context: CGContext) {
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRangeMake(0, 0), nil,
            CGSize(width: rect.width, height: .greatestFiniteMagnitude), nil
        )
        let height = max(rect.height, ceil(fitted.height))
        let path = CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height)
        let frame = CTFramesetterCreateFrame(
            framesetter, CFRangeMake(0, 0), CGPath(rect: path, transform: nil), nil
        )
        CTFrameDraw(frame, context)
    }
}

private extension PlatformColor {
    func faded(to level: Double) -> PlatformColor {
        withAlphaComponent(cgColor.alpha * CGFloat(level))
    }
}
