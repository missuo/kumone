#if os(macOS) && DEBUG
import AppKit
import Combine

// A developer window for listening tests: what AutoMix is doing, right now,
// without tailing a log while trying to hear a seam. macOS only — there is no
// AutoMix on iOS (every plan is `.gapless`), so there is nothing to watch.
//
// DEBUG builds only (as is its menu item in `MainMenu+Mac`).
// `Scripts/build-app.sh` defaults to the `debug` configuration, so the builds
// that go to the listening machine keep it; release builds never show it.
// `AutoMixDebugModel` itself stays compiled everywhere and is inert unless
// this panel opens it.
//
// Labels are hardcoded English and deliberately never localized: developer
// jargon has no place in the zh-Hans string tables.
//
// Each group is a list of keyed items rebuilt from the model on every change;
// when an item list keeps its keys (the common case — the position ticking),
// the existing views just take the new values, so the window never rebuilds
// under a pointer or a text field being typed in.

@MainActor
final class AutoMixDebugViewController: NSViewController {
    static let windowID = "automix-debug"
    static let windowTitle = String("AutoMix Debug")
    static let menuTitle = String("Debug")

    private let model = AutoMixDebugModel.shared
    private var showAllCandidates = false
    /// The note that will ride along with the next mark. Cleared on write, so
    /// a note is never silently attached to two different seams.
    fileprivate var markNote = ""
    private let alwaysOnTop = NSButton(checkboxWithTitle: "Always on top", target: nil, action: nil)
    private let groupsStack = NSStackView()
    private var groups: [String: DebugGroupView] = [:]
    private var bag = CancellableBag()

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        groupsStack.orientation = .vertical
        groupsStack.alignment = .leading
        groupsStack.spacing = 14
        groupsStack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        document.addPinned(groupsStack)

        for (key, title) in [("now", "Now"), ("order", "Queue order"), ("next", "Next (prefetch)"),
                             ("plan", "Plan (armed)"), ("prerender", "Stem pre-render"),
                             ("controls", "Controls (debug overrides)"), ("seams", "Last transitions")] {
            let group = DebugGroupView(title: title, owner: self)
            groups[key] = group
            groupsStack.addArrangedSubview(group)
            group.widthAnchor.constraint(equalTo: groupsStack.widthAnchor, constant: -28).isActive = true
        }

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        alwaysOnTop.font = DebugStyle.font
        alwaysOnTop.target = self
        alwaysOnTop.action = #selector(toggleAlwaysOnTop)
        let mirror = DebugStyle.label("mirror of PlayerService — read only", color: .tertiaryLabelColor)
        let footer = NSStackView(views: [alwaysOnTop, NSView(), mirror])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(scroll)
        root.addSubview(separator)
        root.addSubview(footer)
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            separator.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.topAnchor.constraint(equalTo: separator.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            // Wide enough for the queue-order candidate table's ten columns;
            // the scroll view only scrolls vertically.
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 560),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 460),
        ])
        view = root
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // The model only publishes while a window is open; nothing ticks for a
        // panel nobody has asked for.
        model.activate()
        bag.removeAll()
        coalescedChanges(of: model) { [weak self] in self?.render() }
            .store(in: &bag)
        render()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.deactivate()
        bag.removeAll()
        alwaysOnTop.state = .off
        view.window?.level = .normal
    }

    @objc private func toggleAlwaysOnTop() {
        view.window?.level = alwaysOnTop.state == .on ? .floating : .normal
    }

    // MARK: Rendering

    private func render() {
        let snapshot = model.snapshot
        groups["now"]?.apply(nowItems(snapshot.now))
        groups["order"]?.apply(orderItems(snapshot.order))
        groups["next"]?.apply(nextItems(snapshot.next))
        groups["plan"]?.apply(planItems(snapshot))
        groups["prerender"]?.apply([.row("state", snapshot.prerender.label)])
        groups["controls"]?.apply(controlItems(snapshot))
        groups["seams"]?.apply(seamItems(snapshot.seams))
    }

    private func nowItems(_ now: AutoMixDebugNow) -> [DebugItem] {
        [
            .row("track", now.title ?? "—"),
            .row("phase", now.phase),
            .row("deck", now.deck),
            .row("position", "\(AutoMixDebugFormat.clock(now.position)) / \(AutoMixDebugFormat.clock(now.duration))"),
            .row("trim", String(format: "%+.2f dB", now.trimDB)),
            .row("analysis", now.analyzed ? "in hand" : "none"),
            // The rate goes red when it is bent with no transition to account
            // for it — that combination *is* the watery-playback bug.
            DebugItem(key: "deck A", kind: .deck("deck A", now.deckA)),
            DebugItem(key: "deck B", kind: .deck("deck B", now.deckB)),
        ]
    }

    private func nextItems(_ next: AutoMixDebugNext) -> [DebugItem] {
        var items: [DebugItem] = [.row("track", next.title ?? "—"), .row("stage", next.stage.label)]
        if let bpm = next.bpm {
            items.append(.row("bpm", String(format: "%.2f (conf %.2f)", bpm, next.bpmConfidence ?? 0)))
        }
        if let key = next.key { items.append(.row("key", key)) }
        if let lufs = next.lufs { items.append(.row("loudness", String(format: "%.1f LUFS", lufs))) }
        if let count = next.sectionCount {
            items.append(.row("sections", "\(count) (conf " + String(format: "%.2f", next.structureConfidence ?? 0) + ")"))
        }
        if next.title != nil { items.append(.row(".lrc", next.hasLyricSidecar ? "present" : "missing")) }
        return items
    }

    /// The queue-order pick: what the selector is choosing between, and the
    /// arithmetic that decided it. Present in every mode — reading "mode
    /// listed" is how you find out the switch is off.
    private func orderItems(_ order: AutoMixDebugOrder) -> [DebugItem] {
        var items: [DebugItem] = [.row("mode", order.mode)]
        guard order.mode == "autoMix" else { return items }
        items += [
            .row("state", order.state),
            .row("pool", "\(order.analyzed)/\(order.poolSize) analyzed"),
            .row("escalation", "round \(order.rounds) · \(order.downloads)/\(order.downloadBudget) downloads"),
            .row("lookahead", order.lookahead.isEmpty ? "—" : "provisional · " + order.lookahead.joined(separator: "  →  ")),
            .row("deadline", order.deadline.map { AutoMixDebugFormat.clock($0) + String(format: " (%.0fs)", $0) } ?? "—"),
        ]
        guard !order.candidates.isEmpty else {
            items.append(.row("candidates", "none scored yet"))
            return items
        }
        items.append(DebugItem(key: "candidate-header", kind: .candidateHeader))
        // Best-first, so the chosen candidate is always in the visible five.
        let shown = showAllCandidates ? order.candidates : Array(order.candidates.prefix(5))
        for (index, candidate) in shown.enumerated() {
            items.append(DebugItem(key: "candidate-\(index)", kind: .candidate(candidate)))
        }
        if order.candidates.count > 5 {
            let title = showAllCandidates ? "show top 5" : "show all (\(order.candidates.count))"
            items.append(DebugItem(key: "candidate-more", kind: .link(title) { [weak self] in
                guard let self else { return }
                self.showAllCandidates.toggle()
                self.render()
            }))
        }
        items.append(DebugItem(key: "candidate-legend", kind: .footnote(
            "tempo / key / style / energy are 0–1 and only sort inside a tier; aging is unbounded, "
                + "which is what keeps a track from starving.")))
        return items
    }

    private func planItems(_ snapshot: AutoMixDebugSnapshot) -> [DebugItem] {
        var items: [DebugItem] = []
        if let note = snapshot.forceNote {
            items.append(DebugItem(key: "force-note", kind: .note(note, .systemOrange)))
        }
        guard let plan = snapshot.plan else {
            items.append(.row("state", "nothing armed"))
            return items
        }
        items += [
            .row("kind", plan.kind),
            .row("out point", AutoMixDebugFormat.clock(plan.outPoint) + (plan.outPoint.map { String(format: " (%.2fs)", $0) } ?? "")),
            .row("in point", plan.inPoint.map { String(format: "%.2fs", $0) } ?? "—"),
            .row("overlap", String(format: "%.2fs", plan.overlap) + (plan.overlapBars.map { " / \($0) bars" } ?? "")),
        ]
        if let out = plan.outgoingRate, let incoming = plan.incomingRate {
            items.append(.row("rates", String(format: "out ×%.4f · in ×%.4f", out, incoming)))
        }
        items.append(.row("style", plan.outroEffect + (plan.stagedEQ ? " · stagedEQ" : "")
                          + (plan.stemTechnique.map { " · \($0)" } ?? "")))
        // A score the compiler refused at arming time says so here, with the
        // compiler's sentence: a planning verdict, not a pre-render failure.
        items.append(.row("score", snapshot.scoreRow))
        if let aim = plan.aim { items.append(.row("aim", aim)) }
        if let intent = plan.intent { items.append(.row("intent", intent)) }
        items += [
            .row("ride", String(format: "%+.2f dB", plan.rideDB)),
            .row("out section", plan.outSection ?? "no structure"),
            .row("in source", plan.inPointSource ?? "—"),
            .row("countdown", countdown(to: plan.outPoint, position: snapshot.now.position)),
        ]
        return items
    }

    // MARK: Controls
    //
    // Everything below *changes* what the player does, which is why it lives in
    // one group under a heading that says so, and why every active override is
    // badged: a listening note must never record an overridden seam as an
    // organic one. Buttons are disabled with their reason showing rather than
    // hidden — "why can't I press this" is itself diagnostic.

    private func controlItems(_ snapshot: AutoMixDebugSnapshot) -> [DebugItem] {
        let overrides = model.overrides
        var items: [DebugItem] = []
        if overrides.isActive {
            items.append(DebugItem(key: "badges", kind: .badges(overrides.badges)))
        }
        func toggle(_ label: String, _ key: WritableKeyPath<AutoMixOverrides, Bool>) {
            items.append(DebugItem(key: "toggle-\(label)", kind: .toggle(label, overrides[keyPath: key]) { on in
                var next = AutoMixDebugModel.shared.overrides
                next[keyPath: key] = on
                PlayerService.shared.setOverrides(next)
            }))
        }
        toggle("Force beat switch", \.forceBeatMatch)
        if overrides.forceBeatMatch {
            items.append(.row("gates", "loudness / timbre / tempo-clash / key / vocal-clash: off"))
            items.append(.row("window", String(format: "bpm Δ ≤ %.0f %% · rate ≤ ±%.0f %%",
                                               AutoMixDebugOverrides.forcedBPMDeltaCap * 100,
                                               AutoMixDebugOverrides.forcedRateCap * 100)))
        }
        toggle("Disable tempo ramp", \.disableTempoRamp)
        toggle("Disable dominant-deck blend", \.disableDominantDeckBlend)
        toggle("Disable two-clock exchange", \.disableTwoClockExchange)
        toggle("Transition score (cut / throw / tension cut / bed)", \.enableScore)
        toggle("Intent layer (material decides the family)", \.enableIntent)
        if overrides.enableScore {
            items.append(.row("score", "one template off the ladder its intent class allows;"
                              + " the live path still blends unless the segment arms"))
        }
        toggle("Body level (trim to −11 LUFS, not −14)", \.enableBodyLevel)
        if overrides.enableBodyLevel {
            items.append(.row("bodyLevel", String(
                format: "house level %.0f LUFS — median trim −2.0 dB over the cached corpus, against −5.0 dB at −14",
                AutoMixDebugOverrides.bodyLevelTargetLUFS)))
        }
        toggle("Seam level (ride capped to the body's level)", \.enableSeamLevel)
        if overrides.enableSeamLevel {
            items.append(.row("seamLevel", String(
                format: "ride ≤ +%.0f dB / −%.0f dB (was ±4) — a seam never louder"
                    + " than a body, a song never opening more than %.0f dB under it",
                AutoMixDebugOverrides.seamRideMaxDB, AutoMixDebugOverrides.seamRideMaxCutDB,
                AutoMixDebugOverrides.seamRideMaxCutDB)))
        }
        toggle("Master limiter (−1 dBFS, retires the bent-rate pad)", \.enableMasterLimiter)
        if overrides.enableMasterLimiter {
            items.append(.row("limiter", String(
                format: "peak limiter at %+.0f dBFS after the mixer — the outgoing"
                    + " deck is no longer ducked 4–7 dB for the 15–25 s before a seam",
                DeckChain.masterCeilingDBFS)))
        }
        toggle("Force live path (no stem pre-render)", \.forceLivePath)
        toggle("Verbose engine trace (knob ring + stall watchdog)", \.verboseEngineTrace)
        if overrides.verboseEngineTrace {
            items.append(.row("trace", "every fader / rate / schedule write, dumped to"
                              + " Application Support/Kumone/seamtraces at each seam, stall or alarm"))
            items.append(DebugItem(key: "dump", kind: .button("Dump trace now", enabled: true, trailing: nil) {
                PlayerService.shared.dumpEngineTrace(reason: "manual")
            }))
            items.append(DebugItem(key: "capture", kind: .button("Capture 8 s now", enabled: true, trailing: nil) {
                PlayerService.shared.captureOutputNow()
            }))
        }

        items.append(DebugItem(key: "divider-latency", kind: .divider))
        items += seamLatencyItems(snapshot.seamLatency)
        items.append(DebugItem(key: "divider-jump", kind: .divider))
        items += jumpItems()
        items.append(DebugItem(key: "divider-mark", kind: .divider))
        items.append(DebugItem(key: "mark-armed", kind: .mark(nil, "Mark the armed seam", model.markCount)))
        return items
    }

    /// Did the splice's two identity crossfades line up? — the head and tail
    /// offsets the engine measures from its own output taps, next to the
    /// compensation it is applying to the head because of them. Blank until
    /// the first splice of the session has played.
    private func seamLatencyItems(_ latency: SeamLatencyStore.Report) -> [DebugItem] {
        let calibration = latency.calibration
        let applied = latency.appliedMilliseconds.map {
            String(format: "%+.1f ms%@", $0, latency.pinned ? " (pinned)" : "")
        } ?? "—"
        let tail = calibration.tailCount > 0
            ? String(format: " · tail %+.1f ms (n=%d, observed only)", calibration.tailMilliseconds, calibration.tailCount)
            : ""
        return [
            .row("head offset", latency.lastHead ?? "— no splice yet this session"),
            .row("tail offset", latency.lastTail ?? "— no splice yet this session"),
            .row("head latency", String(format: "applied %@ · calibration %+.1f ms (n=%d)%@",
                                        applied, calibration.headMilliseconds, calibration.headCount, tail)),
            DebugItem(key: "pin", kind: .pin(model.overrides.headLatencyCompensationMS,
                                             calibrated: calibration.headMilliseconds.rounded())),
        ]
    }

    private func jumpItems() -> [DebugItem] {
        let blocker = PlayerService.shared.seamJumpBlocker
        let jump = PlayerService.shared.seamJumpPlan()
        let trailing = blocker ?? jump.map {
            String(format: "→ %@ (lead %.0fs)", AutoMixDebugFormat.clock($0.target), $0.lead)
        }
        var items = [DebugItem(key: "jump", kind: .button("Jump to seam", enabled: blocker == nil, trailing: trailing,
                                                          trailingSecondary: blocker != nil) {
            PlayerService.shared.jumpToArmedSeam()
        })]
        if let jump {
            items.append(.row("lead set by", jump.reason))
            if jump.losesPrerender {
                items.append(DebugItem(key: "jump-loses", kind: .note(
                    "the track cannot hold the pre-render's runway — this seam will take the live fallback",
                    .systemOrange)))
            }
        }
        return items
    }

    private func seamItems(_ seams: [AutoMixDebugSeam]) -> [DebugItem] {
        guard !seams.isEmpty else { return [.row("state", "none this session")] }
        var items: [DebugItem] = []
        for seam in seams {
            let prefix = "seam-\(seam.id)-"
            func row(_ label: String, _ value: String) {
                items.append(DebugItem(key: prefix + label, kind: .row(label, value)))
            }
            items.append(DebugItem(key: prefix + "title", kind: .title("\(seam.from ?? "—")  →  \(seam.to ?? "—")")))
            row("path", seam.path)
            row("executed", "\(seam.executedKind) · out " + AutoMixDebugFormat.clock(seam.executedOutPoint)
                + String(format: " · overlap %.2fs", seam.executedOverlap))
            row("planned", seam.planned.map {
                "\($0.kind) · out " + AutoMixDebugFormat.clock($0.outPoint)
                    + String(format: " · overlap %.2fs", $0.overlap)
                    + ($0.stemTechnique.map { " · \($0)" } ?? "")
                    + ($0.score.map { " · score=\($0)" } ?? "")
                    + ($0.aim.map { " · \($0)" } ?? "")
            } ?? "—")
            // The intent gets its own row: it is a paragraph, not a chip, and
            // it is the thing a mark on this seam is mostly about.
            if let intent = seam.planned?.intent { row("intent", intent) }
            row("fallback", seam.fallback ?? "none — ran as planned")
            row("pre-render", seam.prerender)
            if !seam.overrides.isEmpty { row("overrides", seam.overrides.joined(separator: " ")) }
            row("config", seam.configFingerprint)
            if seam.id == seams.first?.id { items += replayItems(seam, prefix: prefix) }
            items.append(DebugItem(key: prefix + "mark", kind: .mark(seam, "mark", model.markCount)))
            if seam.id != seams.last?.id { items.append(DebugItem(key: prefix + "divider", kind: .divider)) }
        }
        return items
    }

    /// Re-queue the recorded pair and jump to just before the seam. Only
    /// offered on the newest entry — "replay the thing I just heard" is the
    /// whole use.
    private func replayItems(_ seam: AutoMixDebugSeam, prefix: String) -> [DebugItem] {
        let blocker = PlayerService.shared.seamReplayBlocker(seam)
        var items = [DebugItem(key: prefix + "replay", kind: .button(
            "Replay this seam", enabled: blocker == nil,
            trailing: blocker ?? "replaces the queue with these two tracks", trailingSecondary: true) {
                PlayerService.shared.replaySeam(seam)
            })]
        if let diff = model.replayDiff {
            items.append(DebugItem(key: prefix + "diff", kind: .note("re-planned differently: \(diff)", .systemOrange)))
        }
        return items
    }

    /// "T−mm:ss to out point", or why there is no countdown to give.
    private func countdown(to outPoint: TimeInterval?, position: TimeInterval) -> String {
        guard let outPoint else { return "— (no out point: gapless)" }
        let remaining = outPoint - position
        guard remaining > 0 else { return "T+00:00 (out point passed)" }
        return String(format: "T−%02d:%02d", Int(remaining) / 60, Int(remaining) % 60)
    }

    // MARK: Marks

    fileprivate func mark(_ verdict: AutoMixFeedbackEntry.Verdict, _ seam: AutoMixDebugSeam?) {
        PlayerService.shared.markSeam(verdict: verdict, note: markNote, seam: seam)
        setMarkNote("", from: nil)
    }

    /// One note, shared by every mark field on the panel: typing in any of
    /// them shows in all of them.
    fileprivate func setMarkNote(_ note: String, from source: NSTextField?) {
        markNote = note
        for group in groups.values {
            group.forEachMarkField { field in
                if field !== source, field.stringValue != note { field.stringValue = note }
            }
        }
    }
}

// MARK: - Items

private struct DebugItem {
    enum Kind {
        case row(String, String)
        case deck(String, AutoMixDebugDeck)
        case note(String, NSColor)
        case footnote(String)
        case title(String)
        case badges([String])
        case toggle(String, Bool, (Bool) -> Void)
        case button(String, enabled: Bool, trailing: String?, trailingSecondary: Bool = false, () -> Void)
        case link(String, () -> Void)
        case candidateHeader
        case candidate(AutoMixDebugCandidate)
        case divider
        /// The pinned head-latency compensation (nil: not pinned) and where
        /// the calibration has got to.
        case pin(Double?, calibrated: Double)
        case mark(AutoMixDebugSeam?, String, Int)
    }

    var key: String
    var kind: Kind

    static func row(_ label: String, _ value: String) -> DebugItem {
        DebugItem(key: "row-\(label)", kind: .row(label, value))
    }
}

private enum DebugStyle {
    static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func label(_ text: String, font: NSFont = DebugStyle.font, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func wrapping(_ text: String, font: NSFont = DebugStyle.font, color: NSColor = .labelColor,
                         selectable: Bool = false) -> WrappingLabel {
        let label = WrappingLabel(wrappingLabelWithString: text)
        label.font = font
        label.textColor = color
        label.isSelectable = selectable
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return label
    }

    static func button(_ title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.font = font
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    static func plainButton(_ title: String, size: CGFloat = 10, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.isBordered = false
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: font(size), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    static func setPlainTitle(_ button: NSButton, _ title: String, size: CGFloat = 10) {
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: font(size), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
    }
}

/// A wrapping label that measures its height at the width it was given.
private final class WrappingLabel: NSTextField {
    override func layout() {
        super.layout()
        if abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
            preferredMaxLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}

// MARK: - Group

/// A titled block: uppercased caption, then the items, on a faint 6pt card.
private final class DebugGroupView: NSView {
    private let stack = NSStackView()
    private var keys: [String] = []
    private var itemViews: [DebugItemView] = []
    private weak var owner: AutoMixDebugViewController?

    init(title: String, owner: AutoMixDebugViewController) {
        self.owner = owner
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        let caption = DebugStyle.label(title.uppercased(), font: DebugStyle.font(10, .semibold),
                                       color: .secondaryLabelColor)
        let outer = NSStackView(views: [caption, stack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 3
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        addPinned(outer, insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        stack.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = resolvedCGColor(.primary(0.04))
    }

    func apply(_ items: [DebugItem]) {
        let next = items.map(\.key)
        if next == keys {
            for (view, item) in zip(itemViews, items) { view.update(item.kind) }
            return
        }
        keys = next
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let owner else { return }
        itemViews = items.map { DebugItemView.make($0.kind, owner: owner) }
        for view in itemViews {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    func forEachMarkField(_ body: (NSTextField) -> Void) {
        for case let mark as MarkItemView in itemViews { body(mark.field) }
    }
}

// MARK: - Item views

private class DebugItemView: NSView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ kind: DebugItem.Kind) {}

    static func make(_ kind: DebugItem.Kind, owner: AutoMixDebugViewController) -> DebugItemView {
        let view: DebugItemView
        switch kind {
        case .row: view = RowItemView()
        case .deck: view = DeckItemView()
        case .note, .footnote, .title: view = TextItemView()
        case .badges: view = BadgesItemView()
        case .toggle: view = ToggleItemView()
        case .button: view = ButtonItemView()
        case .link: view = LinkItemView()
        case .candidateHeader, .candidate: view = CandidateItemView()
        case .divider: view = DividerItemView()
        case .pin: view = PinItemView()
        case .mark: view = MarkItemView(owner: owner)
        }
        view.update(kind)
        return view
    }
}

/// `label` (76pt, secondary) · value (selectable, wraps) · copy.
private final class RowItemView: DebugItemView {
    /// Wraps rather than truncates a label longer than its column.
    private let label = DebugStyle.wrapping("", color: .secondaryLabelColor)
    private let value = DebugStyle.wrapping("", selectable: true)
    private var copy: NSButton!
    private var copied = (label: "", value: "")
    private var resetTask: Task<Void, Never>?

    override init() {
        super.init()
        copy = DebugStyle.plainButton("copy", target: self, action: #selector(copyRow))
        for view in [label, value, copy!] as [NSView] { addSubview(view) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: 76),
            label.firstBaselineAnchor.constraint(equalTo: value.firstBaselineAnchor),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            // As short as the taller of the two columns allows.
            {
                let hug = heightAnchor.constraint(equalToConstant: 0)
                hug.priority = .init(1)
                return hug
            }(),
            value.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            value.topAnchor.constraint(equalTo: topAnchor),
            value.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            copy.leadingAnchor.constraint(equalTo: value.trailingAnchor, constant: 8),
            copy.trailingAnchor.constraint(equalTo: trailingAnchor),
            copy.firstBaselineAnchor.constraint(equalTo: value.firstBaselineAnchor),
        ])
    }

    deinit { resetTask?.cancel() }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .row(label, value) = kind else { return }
        if self.label.stringValue != label { self.label.stringValue = label }
        if self.value.stringValue != value { self.value.stringValue = value }
    }

    @objc private func copyRow() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(label.stringValue)\t\(value.stringValue)", forType: .string)
        DebugStyle.setPlainTitle(copy, "copied")
        resetTask?.cancel()
        resetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, let self else { return }
            DebugStyle.setPlainTitle(self.copy, "copy")
        }
    }
}

/// One deck's rate and gain stages.
private final class DeckItemView: DebugItemView {
    private let label = DebugStyle.label("", color: .secondaryLabelColor)
    private let rate = DebugStyle.label("")
    private let detail = DebugStyle.wrapping("", color: .secondaryLabelColor)

    override init() {
        super.init()
        for view in [label, rate, detail] { addSubview(view) }
        rate.setContentHuggingPriority(.required, for: .horizontal)
        rate.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: 76),
            rate.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            detail.leadingAnchor.constraint(equalTo: rate.trailingAnchor, constant: 8),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor),
            detail.topAnchor.constraint(equalTo: topAnchor),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.firstBaselineAnchor.constraint(equalTo: detail.firstBaselineAnchor),
            rate.firstBaselineAnchor.constraint(equalTo: detail.firstBaselineAnchor),
        ])
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .deck(name, deck) = kind else { return }
        label.stringValue = name
        rate.stringValue = String(format: "×%.4f", deck.rate)
        rate.font = DebugStyle.font(11, deck.rateIsSuspect ? .bold : .regular)
        rate.textColor = deck.rateIsSuspect ? .systemRed : .labelColor
        let text = String(format: "pad %+.2f · ride %+.2f · trim %+.2f dB · %@",
                          deck.ratePadDB, deck.rideDB, deck.trimDB, deck.role)
        if detail.stringValue != text { detail.stringValue = text }
    }
}

/// A wrapping note (orange warnings), the 9pt legend, or a seam's title.
private final class TextItemView: DebugItemView {
    private let text = DebugStyle.wrapping("")
    private var top: NSLayoutConstraint!

    override init() {
        super.init()
        addSubview(text)
        top = text.topAnchor.constraint(equalTo: topAnchor)
        NSLayoutConstraint.activate([
            top, text.leadingAnchor.constraint(equalTo: leadingAnchor),
            text.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func update(_ kind: DebugItem.Kind) {
        switch kind {
        case let .note(string, color):
            text.font = DebugStyle.font
            text.textColor = color
            text.stringValue = string
        case let .footnote(string):
            text.font = DebugStyle.font(9)
            text.textColor = .tertiaryLabelColor
            text.stringValue = string
            top.constant = 2
        case let .title(string):
            text.font = DebugStyle.font(11, .semibold)
            text.textColor = .labelColor
            text.stringValue = string
            top.constant = 3
        default: break
        }
    }
}

/// The active overrides as orange chips.
private final class BadgesItemView: DebugItemView {
    private let stack = NSStackView()
    private var badges: [String] = []

    override init() {
        super.init()
        stack.orientation = .horizontal
        stack.spacing = 4
        addPinned(stack, insets: NSEdgeInsets(top: 0, left: 0, bottom: 2, right: 0))
        stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor).isActive = true
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .badges(badges) = kind, badges != self.badges else { return }
        self.badges = badges
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for badge in badges {
            let chip = NSView()
            chip.wantsLayer = true
            chip.layer?.cornerRadius = 3
            chip.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.25).cgColor
            let label = DebugStyle.label(badge, font: DebugStyle.font(9, .bold))
            chip.addPinned(label, insets: NSEdgeInsets(top: 2, left: 5, bottom: 2, right: 5))
            stack.addArrangedSubview(chip)
        }
    }
}

private final class ToggleItemView: DebugItemView {
    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var onChange: ((Bool) -> Void)?

    override init() {
        super.init()
        checkbox.font = DebugStyle.font
        checkbox.target = self
        checkbox.action = #selector(changed)
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkbox)
        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor),
            checkbox.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            checkbox.topAnchor.constraint(equalTo: topAnchor),
            checkbox.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .toggle(title, isOn, onChange) = kind else { return }
        if checkbox.title != title { checkbox.title = title }
        checkbox.state = isOn ? .on : .off
        self.onChange = onChange
    }

    @objc private func changed() { onChange?(checkbox.state == .on) }
}

/// A push button with an optional note after it (its blocker, its target).
private final class ButtonItemView: DebugItemView {
    private var button: NSButton!
    private let trailing = DebugStyle.wrapping("")
    private var action: (() -> Void)?

    override init() {
        super.init()
        button = DebugStyle.button("", target: self, action: #selector(press))
        addSubview(button)
        addSubview(trailing)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            trailing.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: 8),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailing.firstBaselineAnchor.constraint(equalTo: button.firstBaselineAnchor),
            trailing.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .button(title, enabled, note, secondary, action) = kind else { return }
        if button.title != title { button.title = title }
        button.isEnabled = enabled
        trailing.stringValue = note ?? ""
        trailing.isHidden = note == nil
        trailing.textColor = secondary ? .secondaryLabelColor : .labelColor
        self.action = action
    }

    @objc private func press() { action?() }
}

/// "show all (n)" / "show top 5".
private final class LinkItemView: DebugItemView {
    private var button: NSButton!
    private var action: (() -> Void)?

    override init() {
        super.init()
        button = DebugStyle.plainButton("", target: self, action: #selector(press))
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .link(title, action) = kind else { return }
        DebugStyle.setPlainTitle(button, title)
        self.action = action
    }

    @objc private func press() { action?() }
}

/// The candidate table: name 128, tier 92, seven 34pt score columns, total 44.
private final class CandidateItemView: DebugItemView {
    private var labels: [NSTextField] = []
    private static let widths: [CGFloat] = [128, 92, 34, 34, 34, 34, 34, 34, 34, 44]

    override init() {
        super.init()
        var previous: NSView?
        for (index, width) in Self.widths.enumerated() {
            let label = DebugStyle.label("")
            label.alignment = index < 2 ? .left : .right
            addSubview(label)
            NSLayoutConstraint.activate([
                label.widthAnchor.constraint(equalToConstant: width),
                label.topAnchor.constraint(equalTo: topAnchor),
                label.bottomAnchor.constraint(equalTo: bottomAnchor),
                label.leadingAnchor.constraint(equalTo: previous?.trailingAnchor ?? leadingAnchor,
                                               constant: previous == nil ? 0 : 6),
            ])
            labels.append(label)
            previous = label
        }
    }

    override func update(_ kind: DebugItem.Kind) {
        let values: [String]
        let font: NSFont
        let color: NSColor
        switch kind {
        case .candidateHeader:
            values = ["candidate", "tier", "tmp", "key", "sty", "enr", "age", "art", "fut", "total"]
            font = DebugStyle.font(9, .semibold)
            color = .secondaryLabelColor
        case let .candidate(c):
            values = [c.title, c.tier]
                + [c.tempo, c.key, c.style, c.energy, c.aging, c.samePenalty, c.future, c.total]
                .map { String(format: "%.2f", $0) }
            font = DebugStyle.font(10, c.chosen ? .bold : .regular)
            color = c.chosen ? NativeTheme.accent : .labelColor
        default: return
        }
        for (label, value) in zip(labels, values) {
            if label.stringValue != value { label.stringValue = value }
            label.font = font
            label.textColor = color
        }
    }
}

private final class DividerItemView: DebugItemView {
    override init() {
        super.init()
        let box = NSBox()
        box.boxType = .separator
        addPinned(box, insets: NSEdgeInsets(top: 3, left: 0, bottom: 3, right: 0))
    }
}

/// "Pin head latency compensation" and, while pinned, a ±1 ms stepper.
/// Pinning starts from wherever the calibration has got to, so turning it on
/// never moves the seam by itself.
private final class PinItemView: DebugItemView {
    private let checkbox = NSButton(checkboxWithTitle: "Pin head latency compensation", target: nil, action: nil)
    private let stepper = NSStepper()
    private let value = DebugStyle.label("")
    private var calibrated: Double = 0

    override init() {
        super.init()
        checkbox.font = DebugStyle.font
        checkbox.target = self
        checkbox.action = #selector(toggled)
        stepper.minValue = SeamLatencyCalibration.bounds.lowerBound
        stepper.maxValue = SeamLatencyCalibration.bounds.upperBound
        stepper.increment = 1
        stepper.target = self
        stepper.action = #selector(stepped)
        let row = NSStackView(views: [checkbox, stepper, value])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.setCustomSpacing(4, after: stepper)
        addPinned(row)
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .pin(pin, calibrated) = kind else { return }
        self.calibrated = calibrated
        checkbox.state = pin != nil ? .on : .off
        stepper.isHidden = pin == nil
        value.isHidden = pin == nil
        if let pin {
            stepper.doubleValue = pin
            value.stringValue = String(format: "%+.0f ms", pin)
        }
    }

    @objc private func toggled() {
        var next = AutoMixDebugModel.shared.overrides
        next.headLatencyCompensationMS = checkbox.state == .on ? calibrated : nil
        PlayerService.shared.setOverrides(next)
    }

    @objc private func stepped() {
        var next = AutoMixDebugModel.shared.overrides
        next.headLatencyCompensationMS = stepper.doubleValue
        PlayerService.shared.setOverrides(next)
    }
}

/// Good / bad plus the shared note field. `seam` nil marks whatever is armed
/// right now; a history entry passes itself.
private final class MarkItemView: DebugItemView, NSTextFieldDelegate {
    let field = NSTextField()
    private let label = DebugStyle.label("", color: .secondaryLabelColor)
    private let count = DebugStyle.label("", color: .tertiaryLabelColor)
    private var seam: AutoMixDebugSeam?
    private weak var owner: AutoMixDebugViewController?

    init(owner: AutoMixDebugViewController) {
        self.owner = owner
        super.init()
        let good = DebugStyle.button("good", target: self, action: #selector(markGood))
        let bad = DebugStyle.button("bad", target: self, action: #selector(markBad))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [label, good, bad, spacer, count])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        field.font = DebugStyle.font
        field.bezelStyle = .roundedBezel
        field.placeholderString = "note (optional) — applies to the next mark"
        field.stringValue = owner.markNote
        field.delegate = self
        let column = NSStackView(views: [buttons, field])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 3
        addPinned(column)
        buttons.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        field.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }

    override func update(_ kind: DebugItem.Kind) {
        guard case let .mark(seam, title, marks) = kind else { return }
        self.seam = seam
        label.stringValue = title
        count.stringValue = "\(marks) marked this session"
    }

    func controlTextDidChange(_ notification: Notification) {
        owner?.setMarkNote(field.stringValue, from: field)
    }

    @objc private func markGood() { owner?.mark(.good, seam) }
    @objc private func markBad() { owner?.mark(.bad, seam) }
}
#endif
