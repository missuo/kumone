import CoreGraphics
import Foundation

/// The turntable's artwork drawn once with Core Graphics, for the native
/// (layer-based) turntables: the record, its platter, the tonearm and its
/// pivot as bitmaps, so spinning the record or swinging the arm is a layer
/// transform and nothing is redrawn while the song plays.
///
/// The shapes, colours and proportions are `VinylRecordView` and
/// `VinylTonearmView`'s. Coordinates here are y-down (SwiftUI's), with the
/// context flipped once up front.
enum VinylDrawing {
    struct RGBA {
        var white: CGFloat
        var alpha: CGFloat = 1
        var red: CGFloat?
        var green: CGFloat?
        var blue: CGFloat?

        static func white(_ white: CGFloat, _ alpha: CGFloat = 1) -> RGBA { RGBA(white: white, alpha: alpha) }
        static func black(_ alpha: CGFloat) -> RGBA { RGBA(white: 0, alpha: alpha) }
        static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> RGBA {
            RGBA(white: 0, alpha: alpha, red: red, green: green, blue: blue)
        }
        static let clear = RGBA(white: 0, alpha: 0)

        var components: [CGFloat] {
            [red ?? white, green ?? white, blue ?? white, alpha]
        }

        var cgColor: CGColor {
            CGColor(colorSpace: VinylDrawing.space, components: components)!
        }

        func mixed(with other: RGBA, _ t: CGFloat) -> RGBA {
            let a = components, b = other.components
            let c = (0..<4).map { a[$0] + (b[$0] - a[$0]) * t }
            return .rgb(c[0], c[1], c[2], c[3])
        }
    }

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: Record

    /// The spinning part: disc, grooves, sheen, label with the cover and the
    /// spindle. `diameter` is the disc; the image is `diameter + 6` square
    /// (the platter's footprint), centred on the disc.
    static func record(diameter: CGFloat, artwork: CGImage?, placeholderGlyph: CGImage?, scale: CGFloat) -> CGImage? {
        let side = diameter + 6
        return image(width: side, height: side, scale: scale) { context in
            let center = CGPoint(x: side / 2, y: side / 2)
            let disc = diameter
            let labelDiameter = disc * 0.64
            let spindle = max(7, disc * 0.032)

            // 2. Disc body and bevelled rim.
            fillRadial(context, center: center, diameter: disc,
                       colors: [.white(0.14), .white(0.08), .white(0.05), .white(0.03)],
                       startRadius: disc * 0.25, endRadius: disc * 0.5)
            strokeGradient(context, center: center, diameter: disc, lineWidth: 1.2, inside: true,
                           colors: [.white(1, 0.25), .white(1, 0.04), .white(1, 0.18), .black(0.6)])

            // 3. Radial diffraction and grooves.
            context.saveGState()
            context.setAlpha(0.9)
            fillConic(context, center: center, diameter: disc - 4, startDegrees: 0, stops: evenStops([
                .white(0.06), .white(0.18), .white(0.05), .white(0.22), .white(0.07), .white(0.16),
                .white(0.05), .white(0.20), .white(0.06), .white(0.18), .white(0.06),
            ]))
            context.restoreGState()
            for index in 0..<18 {
                let factor = 0.68 + (CGFloat(index) / 17) * 0.29
                let major = index % 4 == 0
                strokeGradient(context, center: center, diameter: disc * factor, lineWidth: major ? 0.8 : 0.45,
                               inside: false,
                               colors: [.white(1, major ? 0.14 : 0.06), .black(0.4), .white(1, major ? 0.09 : 0.03)])
            }
            strokeGradient(context, center: center, diameter: disc * 0.98, lineWidth: 0.9, inside: false,
                           colors: [.white(1, 0.18), .white(1, 0.18)])
            strokeGradient(context, center: center, diameter: disc * 0.665, lineWidth: 1.2, inside: false,
                           colors: [.white(1, 0.20), .black(0.5)])

            // 4. Two-lobed specular sheen, screen-blended.
            context.saveGState()
            context.setBlendMode(.screen)
            let tint = RGBA.rgb(0.85, 0.95, 1.0, 0.24)
            fillConic(context, center: center, diameter: disc - 2, startDegrees: 35, stops: [
                (0.0, .clear), (0.08, .white(1, 0.02)), (0.14, .white(1, 0.18)), (0.17, tint),
                (0.20, .white(1, 0.18)), (0.26, .white(1, 0.02)), (0.34, .clear),
                (0.50, .clear), (0.58, .white(1, 0.02)), (0.64, .white(1, 0.18)), (0.67, tint),
                (0.70, .white(1, 0.18)), (0.76, .white(1, 0.02)), (0.84, .clear), (1.0, .clear),
            ])
            context.restoreGState()

            // 5. Label: bevel, cover, rings, spindle.
            context.saveGState()
            setShadow(context, color: .black(0.6), radius: 3, offset: CGSize(width: 0, height: 1), scale: scale)
            fillLinear(context, rect: square(center, labelDiameter + 6), colors: [.white(0.16), .white(0.06)])
            context.restoreGState()

            let labelRect = square(center, labelDiameter)
            context.saveGState()
            context.addEllipse(in: labelRect)
            context.clip()
            if let artwork {
                drawAspectFill(context, artwork, in: labelRect)
            } else {
                fillLinear(context, rect: labelRect, colors: [.white(0.22), .white(0.12)], clipToEllipse: false)
                if let placeholderGlyph {
                    let glyphHeight = labelDiameter * 0.35
                    let aspect = CGFloat(placeholderGlyph.width) / CGFloat(max(placeholderGlyph.height, 1))
                    let size = CGSize(width: glyphHeight * aspect, height: glyphHeight)
                    drawUpright(context, placeholderGlyph,
                                in: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                           width: size.width, height: size.height))
                }
            }
            context.restoreGState()
            strokeGradient(context, center: center, diameter: labelDiameter, lineWidth: 1.5, inside: true,
                           colors: [.black(0.45), .black(0.45)])
            strokeGradient(context, center: center, diameter: labelDiameter * 0.86, lineWidth: 0.8, inside: false,
                           colors: [.white(1, 0.28), .white(1, 0.08)])

            context.saveGState()
            setShadow(context, color: .black(0.5), radius: 1.5, offset: CGSize(width: 0, height: 1), scale: scale)
            fillLinear(context, rect: square(center, spindle * 2.4),
                       colors: [.white(0.95), .white(0.65), .white(0.90), .white(0.40)])
            context.restoreGState()
            strokeGradient(context, center: center, diameter: spindle * 2.4, lineWidth: 0.6, inside: false,
                           colors: [.white(1, 0.6), .white(1, 0.6)])
            context.setFillColor(RGBA.white(0.04).cgColor)
            context.fillEllipse(in: square(center, spindle))
            strokeGradient(context, center: center, diameter: spindle, lineWidth: 0.8, inside: false,
                           colors: [.black(0.9), .black(0.9)])
        }
    }

    /// The still platter under the record, with its drop shadow; drawn apart
    /// from the record so the shadow stays put while the record turns.
    /// Returns the image and the margin around the `diameter + 6` platter.
    static func platter(diameter: CGFloat, scale: CGFloat) -> (image: CGImage?, margin: CGFloat) {
        let shadowRadius = max(16, diameter * 0.08)
        let margin = ceil(shadowRadius * 2 + diameter * 0.04 + 4)
        let side = diameter + 6 + margin * 2
        let image = image(width: side, height: side, scale: scale) { context in
            let center = CGPoint(x: side / 2, y: side / 2)
            let rect = square(center, diameter + 6)
            // Two stacked shadows, as the SwiftUI view's two `.shadow`s.
            context.saveGState()
            setShadow(context, color: .black(0.45), radius: shadowRadius,
                      offset: CGSize(width: 0, height: diameter * 0.04), scale: scale)
            context.setFillColor(RGBA.white(0.04).cgColor)
            context.fillEllipse(in: rect)
            context.restoreGState()
            context.saveGState()
            setShadow(context, color: .black(0.25), radius: 4, offset: CGSize(width: 0, height: 2), scale: scale)
            context.setFillColor(RGBA.white(0.04).cgColor)
            context.fillEllipse(in: rect)
            context.restoreGState()
            fillRadial(context, center: center, diameter: diameter + 6, colors: [.white(0.06), .white(0.02)],
                       startRadius: diameter * 0.3, endRadius: diameter * 0.5)
        }
        return (image, margin)
    }

    // MARK: Tonearm

    struct ArmGeometry {
        /// The arm's frame, as `VinylTonearmView` sizes it.
        let width: CGFloat
        let height: CGFloat
        /// The pivot, from the frame's top-left.
        var pivot: CGPoint { CGPoint(x: width / 2, y: pivotSize * 0.5) }
        var pivotSize: CGFloat { width * 0.46 }
        /// Blank space drawn around the arm (shadow, counterweight, swing).
        var margin: CGFloat { 24 }

        init(height: CGFloat) {
            self.height = height
            width = height * 0.58
        }
    }

    /// The swinging arm: counterweight, tube with its shadow, headshell and
    /// cartridge. The image covers the frame plus `margin` on every side and
    /// the extra `pivot.y` the arm hangs below its frame top.
    static func arm(_ geometry: ArmGeometry, scale: CGFloat) -> CGImage? {
        let margin = geometry.margin
        let width = geometry.width, height = geometry.height
        let pivotY = geometry.pivot.y
        return image(width: width + margin * 2, height: height + pivotY + margin * 2, scale: scale) { context in
            context.translateBy(x: margin, y: margin + pivotY)
            let tube = max(3.5, width * 0.058)
            // The whole arm's soft shadow (x −3, y 5, radius 6), cast by
            // the arm drawn as one group.
            context.saveGState()
            setShadow(context, color: .black(0.4), radius: 6, offset: CGSize(width: -3, height: 5), scale: scale)
            context.beginTransparencyLayer(auxiliaryInfo: nil)

            // Counterweight.
            let weight = CGRect(x: width / 2 - tube * 1.3, y: -height * 0.08, width: tube * 2.6, height: height * 0.15)
            context.saveGState()
            context.addPath(CGPath(roundedRect: weight, cornerWidth: tube * 1.3, cornerHeight: tube * 1.3, transform: nil))
            context.clip()
            drawLinear(context, colors: evenStops([.white(0.75), .white(0.25), .white(0.65)]),
                       from: CGPoint(x: weight.minX, y: weight.midY), to: CGPoint(x: weight.maxX, y: weight.midY))
            context.restoreGState()

            // Tube shadow, blurred (x 2, y 3, radius 2.5).
            let path = armPath(width: width, height: height)
            context.saveGState()
            // Shadow only: draw the stroke far away and let its shadow land.
            context.setShadow(offset: CGSize(width: (2 + 10_000) * scale, height: -3 * scale),
                              blur: 2.5 * 2 * scale, color: RGBA.black(0.35).cgColor)
            context.translateBy(x: -10_000, y: 0)
            context.addPath(path)
            context.setLineWidth(tube * 1.5)
            context.setStrokeColor(RGBA.black(1).cgColor)
            context.strokePath()
            context.restoreGState()

            // Tube.
            context.saveGState()
            context.addPath(path)
            context.setLineWidth(tube)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.replacePathWithStrokedPath()
            context.clip()
            drawLinear(context, colors: evenStops([.white(0.98), .white(0.55), .white(0.92), .white(0.40)]),
                       from: CGPoint(x: 0, y: height / 2), to: CGPoint(x: width, y: height / 2))
            context.restoreGState()

            // Headshell and cartridge, turned 24°.
            let headWidth = width * 0.24, headHeight = height * 0.22
            context.saveGState()
            context.translateBy(x: width * 0.31, y: height * 0.74)
            context.rotate(by: 24 * .pi / 180)
            let plate = CGRect(x: -headWidth / 2, y: -headHeight / 2, width: headWidth, height: headHeight)
            context.saveGState()
            context.addPath(CGPath(roundedRect: plate, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
            context.clip()
            drawLinear(context, colors: evenStops([.white(0.32), .white(0.10)]),
                       from: CGPoint(x: 0, y: plate.minY), to: CGPoint(x: 0, y: plate.maxY))
            context.restoreGState()
            context.addPath(CGPath(roundedRect: plate, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
            context.setLineWidth(0.8)
            context.setStrokeColor(RGBA.white(1, 0.35).cgColor)
            context.strokePath()
            // Finger lift.
            let lift = CGRect(x: headWidth * 0.52 - 1.25, y: -headHeight * 0.1 - headHeight * 0.225,
                              width: 2.5, height: headHeight * 0.45)
            context.saveGState()
            context.addPath(CGPath(roundedRect: lift, cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
            context.clip()
            drawLinear(context, colors: evenStops([.white(0.85), .white(0.4)]),
                       from: CGPoint(x: 0, y: lift.minY), to: CGPoint(x: 0, y: lift.maxY))
            context.restoreGState()
            // Red cartridge band and the stylus, at the plate's bottom.
            let stylusTop = plate.maxY - 3.5 + 1
            let band = CGRect(x: -headWidth * 0.325, y: stylusTop - 1 - 4.5, width: headWidth * 0.65, height: 4.5)
            context.saveGState()
            context.addPath(CGPath(roundedRect: band, cornerWidth: 1, cornerHeight: 1, transform: nil))
            context.clip()
            drawLinear(context, colors: evenStops([.rgb(0.92, 0.22, 0.22), .rgb(0.55, 0.08, 0.08)]),
                       from: CGPoint(x: 0, y: band.minY), to: CGPoint(x: 0, y: band.maxY))
            context.restoreGState()
            context.move(to: CGPoint(x: 0, y: stylusTop + 3.5))
            context.addLine(to: CGPoint(x: -1.5, y: stylusTop))
            context.addLine(to: CGPoint(x: 1.5, y: stylusTop))
            context.closePath()
            context.setFillColor(RGBA.white(0.95).cgColor)
            context.fillPath()
            context.restoreGState()

            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    /// The still pivot base the arm turns on, `pivotSize` square plus a
    /// margin for its shadow (returned).
    static func pivotBase(_ geometry: ArmGeometry, scale: CGFloat) -> (image: CGImage?, margin: CGFloat) {
        let size = geometry.pivotSize
        let margin: CGFloat = 8
        let side = size + margin * 2
        let image = image(width: side, height: side, scale: scale) { context in
            let center = CGPoint(x: side / 2, y: side / 2)
            // Outer drop shadow: a blurred dark disc 2pt low.
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -2 * scale), blur: 6 * scale,
                              color: RGBA.black(0.5).cgColor)
            context.setFillColor(RGBA.black(0.5).cgColor)
            context.fillEllipse(in: square(center, size * 1.1).insetBy(dx: size * 0.05, dy: size * 0.05))
            context.restoreGState()
            fillLinear(context, rect: square(center, size), colors: [.white(0.82), .white(0.35), .white(0.75)])
            strokeGradient(context, center: center, diameter: size, lineWidth: 0.8, inside: false,
                           colors: [.white(1, 0.5), .white(1, 0.5)])
            fillRadial(context, center: center, diameter: size * 0.8, colors: [.white(0.24), .white(0.08)],
                       startRadius: 0, endRadius: size * 0.42)
            context.saveGState()
            setShadow(context, color: .black(0.4), radius: 1, offset: CGSize(width: 0, height: 1), scale: scale)
            fillLinear(context, rect: square(center, size * 0.4), colors: [.white(0.95), .white(0.55), .white(0.85)])
            context.restoreGState()
            context.setFillColor(RGBA.white(0.12).cgColor)
            context.fillEllipse(in: square(center, size * 0.14))
        }
        return (image, margin)
    }

    /// The idle shimmer of the playing arm, in degrees; seamless every 35.2 s
    /// (3.2 s × 11 == 1.1 s × 32). Same curve as `VinylTonearmView`.
    static func wobbleDegrees(at seconds: Double) -> Double {
        let harmonic1 = sin(seconds * 2.0 * .pi / 3.2) * 0.20
        let harmonic2 = sin(seconds * 2.0 * .pi / 1.1 + 0.6) * 0.08
        return harmonic1 + harmonic2
    }

    static let wobblePeriod: Double = 35.2

    private static func armPath(width: CGFloat, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: width * 0.5, y: 0))
        path.addCurve(to: CGPoint(x: width * 0.58, y: height * 0.28),
                      control1: CGPoint(x: width * 0.52, y: height * 0.1),
                      control2: CGPoint(x: width * 0.58, y: height * 0.2))
        path.addCurve(to: CGPoint(x: width * 0.42, y: height * 0.55),
                      control1: CGPoint(x: width * 0.58, y: height * 0.38),
                      control2: CGPoint(x: width * 0.45, y: height * 0.48))
        path.addCurve(to: CGPoint(x: width * 0.31, y: height * 0.74),
                      control1: CGPoint(x: width * 0.38, y: height * 0.62),
                      control2: CGPoint(x: width * 0.33, y: height * 0.70))
        return path
    }

    // MARK: Primitives

    /// A `scale`× bitmap `width × height` points big, y-down.
    static func image(width: CGFloat, height: CGFloat, scale: CGFloat,
                      draw: (CGContext) -> Void) -> CGImage? {
        let pixelWidth = Int(ceil(width * scale)), pixelHeight = Int(ceil(height * scale))
        guard pixelWidth > 0, pixelHeight > 0,
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return context.makeImage()
    }

    private static func square(_ center: CGPoint, _ side: CGFloat) -> CGRect {
        CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    private static func evenStops(_ colors: [RGBA]) -> [(CGFloat, RGBA)] {
        guard colors.count > 1 else { return colors.map { (0, $0) } }
        return colors.enumerated().map { (CGFloat($0.offset) / CGFloat(colors.count - 1), $0.element) }
    }

    /// SwiftUI shadow radius → Core Graphics blur, in device space (the
    /// context's y-down flip does not reach shadows, hence the negated y).
    private static func setShadow(_ context: CGContext, color: RGBA, radius: CGFloat, offset: CGSize, scale: CGFloat) {
        context.setShadow(offset: CGSize(width: offset.width * scale, height: -offset.height * scale),
                          blur: radius * 2 * scale, color: color.cgColor)
    }

    private static func gradient(_ stops: [(CGFloat, RGBA)]) -> CGGradient {
        CGGradient(colorSpace: space, colorComponents: stops.flatMap { $0.1.components },
                   locations: stops.map { $0.0 }, count: stops.count)!
    }

    private static func drawLinear(_ context: CGContext, colors: [(CGFloat, RGBA)], from: CGPoint, to: CGPoint) {
        context.drawLinearGradient(gradient(colors), start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// A circle filling `rect`, top-leading → bottom-trailing gradient.
    private static func fillLinear(_ context: CGContext, rect: CGRect, colors: [RGBA], clipToEllipse: Bool = true) {
        context.saveGState()
        if clipToEllipse {
            // Clipping drops a shadow set on the context; draw the shape
            // once (casting it) before filling it with the gradient.
            context.setFillColor(colors.first?.cgColor ?? RGBA.clear.cgColor)
            context.fillEllipse(in: rect)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.addEllipse(in: rect)
            context.clip()
        }
        drawLinear(context, colors: evenStops(colors), from: CGPoint(x: rect.minX, y: rect.minY),
                   to: CGPoint(x: rect.maxX, y: rect.maxY))
        context.restoreGState()
    }

    private static func fillRadial(_ context: CGContext, center: CGPoint, diameter: CGFloat, colors: [RGBA],
                                   startRadius: CGFloat, endRadius: CGFloat) {
        context.saveGState()
        context.addEllipse(in: square(center, diameter))
        context.clip()
        context.drawRadialGradient(gradient(evenStops(colors)), startCenter: center, startRadius: startRadius,
                                   endCenter: center, endRadius: endRadius,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    /// A circle stroke filled with a top-leading → bottom-trailing gradient;
    /// `inside` keeps the stroke within the circle (`strokeBorder`).
    private static func strokeGradient(_ context: CGContext, center: CGPoint, diameter: CGFloat, lineWidth: CGFloat,
                                       inside: Bool, colors: [RGBA]) {
        let rect = square(center, diameter)
        let path = inside ? rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2) : rect
        context.saveGState()
        context.addEllipse(in: path)
        context.setLineWidth(lineWidth)
        context.replacePathWithStrokedPath()
        context.clip()
        drawLinear(context, colors: evenStops(colors), from: CGPoint(x: rect.minX, y: rect.minY),
                   to: CGPoint(x: rect.maxX, y: rect.maxY))
        context.restoreGState()
    }

    /// An angular gradient: colour at a clockwise angle from 3 o'clock,
    /// starting at `startDegrees`, drawn as thin overlapping wedges.
    private static func fillConic(_ context: CGContext, center: CGPoint, diameter: CGFloat, startDegrees: CGFloat,
                                  stops: [(CGFloat, RGBA)]) {
        func color(at location: CGFloat) -> RGBA {
            guard let first = stops.first else { return .clear }
            if location <= first.0 { return first.1 }
            for index in 1..<stops.count where location <= stops[index].0 {
                let (l0, c0) = stops[index - 1], (l1, c1) = stops[index]
                return c0.mixed(with: c1, l1 > l0 ? (location - l0) / (l1 - l0) : 0)
            }
            return stops[stops.count - 1].1
        }
        let radius = diameter / 2
        let segments = 360
        context.saveGState()
        context.addEllipse(in: square(center, diameter))
        context.clip()
        context.setShouldAntialias(false)
        for segment in 0..<segments {
            let t = (CGFloat(segment) + 0.5) / CGFloat(segments)
            let start = (startDegrees + CGFloat(segment) * 360 / CGFloat(segments)) * .pi / 180
            let end = start + (360 / CGFloat(segments) + 0.6) * .pi / 180
            context.move(to: center)
            context.addArc(center: center, radius: radius + 1, startAngle: start, endAngle: end, clockwise: false)
            context.closePath()
            context.setFillColor(color(at: t).cgColor)
            context.fillPath()
        }
        context.restoreGState()
    }

    private static func drawAspectFill(_ context: CGContext, _ image: CGImage, in rect: CGRect) {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard width > 0, height > 0 else { return }
        let scale = max(rect.width / width, rect.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        drawUpright(context, image, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                               width: size.width, height: size.height))
    }

    /// `CGContext.draw` puts an image's first row at the bottom; in this
    /// y-down context that is upside down, so flip around the rect.
    private static func drawUpright(_ context: CGContext, _ image: CGImage, in rect: CGRect) {
        context.saveGState()
        context.translateBy(x: 0, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.height))
        context.restoreGState()
    }
}
