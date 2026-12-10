#if os(macOS)
// `ArtworkImageView` — the native `CachedAsyncImage`. Set `url`; the view
// shows a decoded image from `ImageCache.shared` synchronously when it is in
// memory, otherwise the placeholder (quaternary fill + music note, as the
// SwiftUI default) until the cache delivers a preview or the full image.
// Changing `url` (cell reuse) cancels the previous load, and late results for
// an old URL are dropped. Aspect-fill; `cornerRadius` (continuous) or
// `isCircular`; optional hairline border; optional 0.22s crossfade.
import AppKit

final class ArtworkImageView: NSView {
    var url: URL? {
        didSet { if url != oldValue { reload() } }
    }
    var cornerRadius: CGFloat = 0 { didSet { needsLayout = true } }
    var isCircular = false { didSet { needsLayout = true } }
    /// Crossfade the image in when it arrives asynchronously.
    var animatesReveal = true
    /// `.primary.opacity(x)` hairline border, nil for none.
    var borderOpacity: CGFloat? { didSet { updateColors() } }
    var showsPlaceholderGlyph = true { didSet { glyphView.isHidden = !showsPlaceholderGlyph || image != nil } }
    /// The placeholder's SF Symbol (`person.fill` for avatars).
    var placeholderSymbol = "music.note" { didSet { needsLayout = true } }
    /// The placeholder glyph's largest point size.
    var placeholderSymbolSize: CGFloat = 20 { didSet { needsLayout = true } }

    private(set) var image: NSImage?
    private let imageLayer = CALayer()
    private let glyphView = NSImageView()
    private var loadTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        layer?.addSublayer(imageLayer)
        glyphView.image = NSImage.symbol("music.note", pointSize: 20, weight: .medium)
        glyphView.contentTintColor = .quaternaryLabelColor
        glyphView.imageScaling = .scaleNone
        addSubview(glyphView)
        updateColors()
    }

    convenience init(cornerRadius: CGFloat, glyph: Bool = true) {
        self.init(frame: .zero)
        self.cornerRadius = cornerRadius
        showsPlaceholderGlyph = glyph
        glyphView.isHidden = !glyph
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        layer?.cornerRadius = isCircular ? min(bounds.width, bounds.height) / 2 : cornerRadius
        CATransaction.commit()
        let glyphSize = min(placeholderSymbolSize, bounds.height * 0.5)
        glyphView.image = NSImage.symbol(placeholderSymbol, pointSize: max(8, glyphSize), weight: .medium)
        glyphView.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    private func updateColors() {
        // `.quaternary.opacity(0.5)`
        layer?.backgroundColor = resolvedCGColor(NSColor.quaternaryLabelColor.withAlphaComponent(
            NSColor.quaternaryLabelColor.alphaComponent * 0.5))
        if let borderOpacity {
            layer?.borderWidth = 0.5
            layer?.borderColor = resolvedCGColor(.primary(borderOpacity))
        } else {
            layer?.borderWidth = 0
        }
    }

    /// Shows `image` right away (e.g. one already decoded elsewhere).
    func setImage(_ image: NSImage?, animated: Bool = false) {
        self.image = image
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated, !MacMotion.reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.22
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            imageLayer.add(fade, forKey: "reveal")
        }
        imageLayer.contents = image
        CATransaction.commit()
        glyphView.isHidden = image != nil || !showsPlaceholderGlyph
    }

    private func reload() {
        loadTask?.cancel()
        loadTask = nil
        guard let url else {
            setImage(nil)
            return
        }
        if let cached = ImageCache.shared.cachedImage(for: url) {
            setImage(cached)
            return
        }
        setImage(nil)
        loadTask = Task { @MainActor [weak self] in
            let image = await ImageCache.shared.image(for: url) { [weak self] preview in
                guard let self, self.url == url, self.image == nil else { return }
                self.setImage(preview, animated: self.animatesReveal)
            }
            guard !Task.isCancelled, let self, self.url == url, let image else { return }
            self.setImage(image, animated: self.image == nil && self.animatesReveal)
        }
    }
}
#endif
