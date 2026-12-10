#if os(iOS)
import Combine
import UIKit

// The transport rows of the native iOS now-playing layouts. Each observes
// only the player values it shows.

/// One equal-width slot holding a control centred in it.
private func slot(_ view: UIView, alignment: UIControl.ContentHorizontalAlignment = .center) -> UIView {
    let container = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(view)
    var constraints = [
        view.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        view.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor),
    ]
    switch alignment {
    case .leading, .left: constraints.append(view.leadingAnchor.constraint(equalTo: container.leadingAnchor))
    case .trailing, .right: constraints.append(view.trailingAnchor.constraint(equalTo: container.trailingAnchor))
    default: constraints.append(view.centerXAnchor.constraint(equalTo: container.centerXAnchor))
    }
    NSLayoutConstraint.activate(constraints)
    return container
}

// MARK: - Classic row (`controls(showsSoundEffects:)`)

/// Like · shuffle (FM: dislike) · previous · play · next · AirPlay ·
/// [sound effects] · repeat (FM: the roaming mark), in equal-width slots so
/// the row fits any width. The like slot stays while a track is briefly
/// missing, so the others never shift.
final class NowPlayingClassicControlsRow: UIStackView {
    private let player = PlayerService.shared
    private let account = AccountStore.shared
    private var bag = CancellableBag()
    private let like = NowPlayingCircleButton(symbol: "heart", pointSize: 15)
    private let shuffle = NowPlayingCircleButton(symbol: "shuffle", pointSize: 14)
    private let trash = NowPlayingCircleButton(symbol: "trash", pointSize: 14)
    private let previous = NowPlayingCircleButton(symbol: "backward.fill", pointSize: 16)
    let play = NowPlayingPlayButton()
    private let nextButton = NowPlayingCircleButton(symbol: "forward.fill", pointSize: 16)
    let route = NowPlayingRoutePickerButton(diameter: 40, glyphSize: 15)
    let soundEffects = NowPlayingSoundEffectsButton(diameter: 40, glyphSize: 15)
    private let repeatButton = NowPlayingCircleButton(symbol: "repeat", pointSize: 14)
    private let fmMark = UIImageView(image: UIImage(systemName: "wave.3.right.circle.fill",
                                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)))
    private var shuffleSlot: UIView!
    private var trashSlot: UIView!
    private var previousSlot: UIView!
    private var repeatSlot: UIView!
    private var fmSlot: UIView!

    init(showsSoundEffects: Bool) {
        super.init(frame: .zero)
        axis = .horizontal
        distribution = .fillEqually
        alignment = .center
        fmMark.tintColor = UIColor.white.withAlphaComponent(0.5)
        fmMark.contentMode = .center
        fmMark.translatesAutoresizingMaskIntoConstraints = false
        fmMark.widthAnchor.constraint(equalToConstant: 40).isActive = true
        fmMark.heightAnchor.constraint(equalToConstant: 40).isActive = true
        addArrangedSubview(slot(like))
        trashSlot = slot(trash)
        shuffleSlot = slot(shuffle)
        previousSlot = slot(previous)
        addArrangedSubview(trashSlot)
        addArrangedSubview(shuffleSlot)
        addArrangedSubview(previousSlot)
        addArrangedSubview(slot(play))
        addArrangedSubview(slot(nextButton))
        addArrangedSubview(slot(route))
        if showsSoundEffects { addArrangedSubview(slot(soundEffects)) }
        fmSlot = slot(fmMark)
        repeatSlot = slot(repeatButton)
        addArrangedSubview(fmSlot)
        addArrangedSubview(repeatSlot)
        accessibilityIdentifier = "nowPlayingTransport"
        heightAnchor.constraint(equalToConstant: 58).isActive = true

        trash.accessibilityLabel = String(localized: "不喜欢")
        shuffle.accessibilityLabel = String(localized: "随机播放")
        previous.accessibilityLabel = String(localized: "上一首")
        nextButton.accessibilityLabel = String(localized: "下一首")
        repeatButton.accessibilityLabel = String(localized: "循环播放")
        like.addAction(UIAction { [weak self] _ in
            guard let id = self?.player.currentTrack?.id else { return }
            NowPlayingFeedback.tap()
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }, for: .touchUpInside)
        trash.addAction(UIAction { [weak self] _ in self?.player.fmTrash() }, for: .touchUpInside)
        shuffle.addAction(UIAction { [weak self] _ in self?.player.toggleShuffle() }, for: .touchUpInside)
        previous.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.previous() }, for: .touchUpInside)
        play.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.togglePlayPause() }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.next() }, for: .touchUpInside)
        repeatButton.addAction(UIAction { [weak self] _ in self?.player.cycleRepeatMode() }, for: .touchUpInside)

        player.$isPlaying.sinkDistinctOnMain { [weak self] playing in self?.play.isPlaying = playing }.store(in: &bag)
        player.$isFMMode.sinkDistinctOnMain { [weak self] fm in self?.applyFM(fm) }.store(in: &bag)
        player.shuffleEnabledPublisher.sinkDistinctOnMain { [weak self] on in
            self?.shuffle.isActive = on
        }.store(in: &bag)
        player.$repeatMode.sinkDistinctOnMain { [weak self] mode in
            self?.repeatButton.setSymbol(mode == .one ? "repeat.1" : "repeat")
            self?.repeatButton.isActive = mode != .off
            self?.repeatButton.accessibilityValue = NowPlayingControlsText.repeatValue(mode)
        }.store(in: &bag)
        Publishers.CombineLatest(player.$currentTrack.map { $0?.id }, account.$likedTrackIDs)
            .sinkOnMain { [weak self] id, liked in self?.applyLike(id: id, liked: liked) }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// Narrow columns (iPhone landscape, iPad portrait) can't fit nine 40pt
    /// circles: shrink the controls rather than let them overlap.
    override func layoutSubviews() {
        super.layoutSubviews()
        let slots = arrangedSubviews.filter { !$0.isHidden }
        guard !slots.isEmpty else { return }
        let slotWidth = bounds.width / CGFloat(slots.count)
        let scale = min(1, max(slotWidth - 2, 24) / 40)
        let transform = scale < 1 ? CGAffineTransform(scaleX: scale, y: scale) : .identity
        for slot in slots {
            for control in slot.subviews where control.transform != transform && (control as? UIControl)?.isTracking != true {
                control.transform = transform
            }
        }
    }

    private func applyFM(_ fm: Bool) {
        trashSlot.isHidden = !fm
        shuffleSlot.isHidden = fm
        previousSlot.isHidden = fm
        fmSlot.isHidden = !fm
        repeatSlot.isHidden = fm
    }

    private func applyLike(id: Int?, liked: Set<Int>) {
        like.isHidden = id == nil
        let isLiked = id.map { liked.contains($0) } ?? false
        like.setSymbol(isLiked ? "heart.fill" : "heart")
        like.isActive = isLiked
        like.accessibilityLabel = isLiked ? String(localized: "取消喜欢") : String(localized: "喜欢")
    }
}

enum NowPlayingControlsText {
    static func repeatValue(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: return String(localized: "不循环")
        case .all: return String(localized: "列表循环")
        case .one: return String(localized: "单曲循环")
        }
    }
}

extension PlayerService {
    /// `shuffleEnabled` as a publisher on both player flavours.
    var shuffleEnabledPublisher: AnyPublisher<Bool, Never> {
        $shuffleEnabled.eraseToAnyPublisher()
    }
}

// MARK: - Compact transport (`CompactTransportControls`)

/// Previous (FM: dislike) · play/pause · next as big bare glyphs.
final class NowPlayingCompactTransportRow: UIStackView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private let previous = NowPlayingGlyphButton(symbol: "backward.fill", pointSize: 25, weight: .semibold)
    private let play: NowPlayingGlyphButton
    private let nextButton = NowPlayingGlyphButton(symbol: "forward.fill", pointSize: 25, weight: .semibold)
    /// `.minimal`: the queue (leading) and order (trailing) buttons flank it.
    private let queue = NowPlayingGlyphButton(symbol: "list.bullet", pointSize: 20, weight: .semibold)
    private let order = NowPlayingGlyphButton(symbol: "repeat", pointSize: 19, weight: .semibold)
    var onQueue: (() -> Void)?

    init(minimal: Bool) {
        play = NowPlayingGlyphButton(symbol: "play.fill", pointSize: minimal ? 38 : 36, weight: .bold)
        super.init(frame: .zero)
        axis = .horizontal
        distribution = .fillEqually
        alignment = .fill
        if minimal {
            queue.contentAlignment = .leading
            queue.accessibilityLabel = String(localized: "播放列表")
            queue.accessibilityIdentifier = "immersivePlaylistButton"
            queue.addAction(UIAction { [weak self] _ in self?.onQueue?() }, for: .touchUpInside)
            addArrangedSubview(queue)
        }
        addArrangedSubview(previous)
        addArrangedSubview(play)
        addArrangedSubview(nextButton)
        if minimal {
            order.contentAlignment = .trailing
            order.addAction(UIAction { [weak self] _ in self?.player.cyclePlaybackMode() }, for: .touchUpInside)
            addArrangedSubview(order)
        }
        heightAnchor.constraint(equalToConstant: 64).isActive = true
        nextButton.accessibilityLabel = String(localized: "下一首")
        previous.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            NowPlayingFeedback.tap()
            if self.player.isFMMode { self.player.fmTrash() } else { self.player.previous() }
        }, for: .touchUpInside)
        play.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.togglePlayPause() }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.next() }, for: .touchUpInside)

        player.$isPlaying.sinkDistinctOnMain { [weak self] playing in
            self?.play.setSymbol(playing ? "pause.fill" : "play.fill", animated: true)
            self?.play.accessibilityLabel = playing ? String(localized: "暂停") : String(localized: "播放")
        }.store(in: &bag)
        player.$isFMMode.sinkDistinctOnMain { [weak self] fm in
            self?.previous.setSymbol(fm ? "trash" : "backward.fill")
            self?.previous.accessibilityLabel = fm ? String(localized: "不喜欢") : String(localized: "上一首")
            self?.order.isHidden = false
            self?.order.alpha = fm ? 0 : 1
            self?.order.isUserInteractionEnabled = !fm
            self?.order.isAccessibilityElement = !fm
        }.store(in: &bag)
        if minimal {
            Publishers.CombineLatest(player.shuffleEnabledPublisher, player.$repeatMode)
                .sinkOnMain { [weak self] shuffled, mode in self?.applyOrder(shuffled: shuffled, mode: mode) }
                .store(in: &bag)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func applyOrder(shuffled: Bool, mode: RepeatMode) {
        order.setSymbol(shuffled ? "shuffle" : (mode == .one ? "repeat.1" : "repeat"))
        order.tint = shuffled || mode != .off ? NativeTheme.accent : UIColor.white.withAlphaComponent(0.88)
        if shuffled {
            order.accessibilityLabel = String(localized: "随机播放")
        } else {
            switch mode {
            case .off: order.accessibilityLabel = String(localized: "顺序播放")
            case .all: order.accessibilityLabel = String(localized: "列表循环")
            case .one: order.accessibilityLabel = String(localized: "单曲循环")
            }
        }
    }
}

// MARK: - Secondary row (`CompactSecondaryControls`)

/// Lyrics · AirPlay · sound effects · volume · queue, 44pt circles.
final class NowPlayingSecondaryControlsRow: UIStackView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    let lyrics = NowPlayingCircleButton(symbol: "quote.bubble", pointSize: 17, diameter: 44,
                                        tint: UIColor.white.withAlphaComponent(0.72), circle: UIColor.white.withAlphaComponent(0.08))
    let route = NowPlayingRoutePickerButton(diameter: 44, glyphSize: 17, tint: UIColor.white.withAlphaComponent(0.72),
                                            background: UIColor.white.withAlphaComponent(0.08))
    let soundEffects = NowPlayingSoundEffectsButton(diameter: 44, glyphSize: 17)
    let volume = NowPlayingCircleButton(symbol: "speaker.wave.2", pointSize: 17, diameter: 44,
                                        tint: UIColor.white.withAlphaComponent(0.72), circle: UIColor.white.withAlphaComponent(0.08))
    let queue = NowPlayingCircleButton(symbol: "list.bullet", pointSize: 17, diameter: 44,
                                       tint: UIColor.white.withAlphaComponent(0.72), circle: UIColor.white.withAlphaComponent(0.08))

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .horizontal
        distribution = .fillEqually
        alignment = .center
        for view in [lyrics, route, soundEffects, volume, queue] as [UIView] { addArrangedSubview(slot(view)) }
        queue.accessibilityIdentifier = "nowPlayingQueueButton"
        heightAnchor.constraint(equalToConstant: 44).isActive = true
        player.$volume.map(Self.volumeSymbol).removeDuplicates()
            .sinkOnMain { [weak self] symbol in self?.volume.setSymbol(symbol) }
            .store(in: &bag)
        apply(showsLyrics: false, showsQueue: false, showsVolume: false)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    static func volumeSymbol(_ volume: Float) -> String {
        if volume == 0 { return "speaker.slash" }
        if volume < 0.5 { return "speaker.wave.1" }
        return "speaker.wave.2"
    }

    func apply(showsLyrics: Bool, showsQueue: Bool, showsVolume: Bool) {
        let lyricsOn = showsLyrics && !showsQueue
        lyrics.setSymbol(lyricsOn ? "quote.bubble.fill" : "quote.bubble")
        lyrics.isActive = lyricsOn
        lyrics.accessibilityLabel = showsLyrics ? String(localized: "显示封面") : String(localized: "显示歌词")
        volume.isActive = showsVolume
        volume.accessibilityLabel = showsVolume ? String(localized: "关闭音量控制") : String(localized: "显示音量控制")
        queue.isActive = showsQueue
        queue.accessibilityLabel = showsQueue ? String(localized: "关闭播放队列") : String(localized: "显示播放队列")
    }
}

// MARK: - Landscape transport (`landscapeTransportRow`)

/// Previous · play (50) · next · like, bottom-right of the karaoke page.
final class NowPlayingLandscapeTransportRow: UIStackView {
    private let player = PlayerService.shared
    private var bag = CancellableBag()
    private let previous = NowPlayingCircleButton(symbol: "backward.fill", pointSize: 18)
    private let play = NowPlayingPlayButton(diameter: 50, glyphSize: 20)
    private let nextButton = NowPlayingCircleButton(symbol: "forward.fill", pointSize: 18)
    private let like = NowPlayingCircleButton(symbol: "heart", pointSize: 20, tint: UIColor.white.withAlphaComponent(0.85), circle: nil)

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .horizontal
        spacing = 14
        alignment = .center
        for view in [previous, play, nextButton, like] as [UIView] { addArrangedSubview(view) }
        accessibilityIdentifier = "landscapeTransportRow"
        previous.accessibilityLabel = String(localized: "上一首")
        nextButton.accessibilityLabel = String(localized: "下一首")
        previous.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.previous() }, for: .touchUpInside)
        play.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.togglePlayPause() }, for: .touchUpInside)
        nextButton.addAction(UIAction { [weak self] _ in NowPlayingFeedback.tap(); self?.player.next() }, for: .touchUpInside)
        like.addAction(UIAction { [weak self] _ in
            guard let id = self?.player.currentTrack?.id else { return }
            NowPlayingFeedback.tap()
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }, for: .touchUpInside)
        player.$isPlaying.sinkDistinctOnMain { [weak self] playing in self?.play.isPlaying = playing }.store(in: &bag)
        Publishers.CombineLatest(player.$currentTrack.map { $0?.id }, AccountStore.shared.$likedTrackIDs)
            .sinkOnMain { [weak self] id, liked in
                guard let self else { return }
                // Keep the trailing slot so the transport never shifts.
                self.like.alpha = id == nil ? 0 : 1
                self.like.isUserInteractionEnabled = id != nil
                let isLiked = id.map { liked.contains($0) } ?? false
                self.like.setSymbol(isLiked ? "heart.fill" : "heart")
                self.like.isActive = isLiked
                self.like.accessibilityLabel = isLiked ? String(localized: "取消喜欢") : String(localized: "喜欢")
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}

// MARK: - Like button (headers)

/// The 44pt heart of the compact headers (收藏 / 取消收藏).
final class NowPlayingLikeButton: NowPlayingGlyphButtonContainer {
    private var bag = CancellableBag()

    init(pointSize: CGFloat) {
        super.init(symbol: "heart", pointSize: pointSize)
        button.accessibilityIdentifier = "immersiveFavoriteButton"
        button.addAction(UIAction { _ in
            guard let id = PlayerService.shared.currentTrack?.id else { return }
            NowPlayingFeedback.tap()
            Task { await AccountStore.shared.toggleLike(trackID: id) }
        }, for: .touchUpInside)
        Publishers.CombineLatest(PlayerService.shared.$currentTrack.map { $0?.id }, AccountStore.shared.$likedTrackIDs)
            .sinkOnMain { [weak self] id, liked in
                guard let self else { return }
                let isLiked = id.map { liked.contains($0) } ?? false
                self.button.setSymbol(isLiked ? "heart.fill" : "heart")
                self.button.tint = isLiked ? NativeTheme.accent : UIColor.white.withAlphaComponent(0.88)
                self.button.accessibilityLabel = isLiked ? String(localized: "取消收藏") : String(localized: "收藏")
                self.isHidden = id == nil
            }
            .store(in: &bag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A fixed 44pt square around a glyph button.
class NowPlayingGlyphButtonContainer: UIView {
    let button: NowPlayingGlyphButton

    init(symbol: String, pointSize: CGFloat) {
        button = NowPlayingGlyphButton(symbol: symbol, pointSize: pointSize, weight: .medium,
                                       tint: UIColor.white.withAlphaComponent(0.88))
        super.init(frame: .zero)
        addPinnedSubview(button)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
