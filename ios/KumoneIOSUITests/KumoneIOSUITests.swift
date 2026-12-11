import XCTest

final class KumoneIOSUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testExample() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(true)
    }

    /// Walks the native shell and writes screenshots for review. Needs the
    /// network and a configured upstream, so it only runs when a directory
    /// is given: `TEST_RUNNER_KUMONE_SHOT_DIR=/path xcodebuild test …`.
    @MainActor
    func testShellTour() throws {
        guard let directory = ProcessInfo.processInfo.environment["KUMONE_SHOT_DIR"] else {
            throw XCTSkip("Set TEST_RUNNER_KUMONE_SHOT_DIR to run the screenshot tour.")
        }
        let app = XCUIApplication()
        // No update sheet over the tour (a fresh simulator checks GitHub on
        // launch); extra settings as `-key value` pairs in KUMONE_LAUNCH_ARGS.
        app.launchArguments += ["-settings.autoCheckUpdates", "<false/>"]
        app.launchArguments += (ProcessInfo.processInfo.environment["KUMONE_LAUNCH_ARGS"] ?? "")
            .split(separator: " ").map(String.init)
        let tour = ShellTour(app: app, directory: directory)
        try tour.run(steps: ProcessInfo.processInfo.environment["KUMONE_TOUR"] ?? "tabs,library,settings,push,play,nowplaying")
    }
}

@MainActor
private struct ShellTour {
    let app: XCUIApplication
    let directory: String

    func run(steps: String) throws {
        let steps = Set(steps.split(separator: ",").map(String.init))
        if steps.contains("np") {
            try nowPlayingTour()
            return
        }
        app.launch()
        sleep(6)
        answerFirstLaunchGate()
        shot("00-launch")

        if steps.contains("tabs") {
            for (index, tab) in [["精选", "Explore"], ["漫游", "Radio"], ["我的", "Library"], ["搜索", "Search"], ["推荐", "Home"]].enumerated() {
                tapTab(tab)
                sleep(3)
                shot("01-tab-\(index)-\(tab[1].lowercased())")
            }
        }
        if steps.contains("library") {
            tapTab(["我的", "Library"])
            sleep(1)
            let downloaded = button(["已下载", "Downloaded"], in: app.cells)
            if downloaded.waitForExistence(timeout: 3) {
                downloaded.tap()
                sleep(2)
                shot("02-library-pushed-downloaded")
                app.navigationBars.buttons.element(boundBy: 0).tap()
                sleep(1)
            }
        }
        if steps.contains("settings") {
            tapTab(["我的", "Library"])
            sleep(1)
            let settings = button(["设置", "Settings"], in: app.navigationBars)
            if settings.waitForExistence(timeout: 3) {
                settings.tap()
                sleep(2)
                shot("03-settings-sheet")
                app.swipeDown(velocity: .fast)
                sleep(2)
                shot("03-settings-dismissed")
            }
        }
        if steps.contains("settingsfull") {
            try settingsTour()
        }
        if steps.contains("loginfull") {
            tapTab(["我的", "Library"])
            sleep(1)
            let login = app.cells.matching(NSPredicate(format: "label BEGINSWITH '登录账号' OR label BEGINSWITH 'Sign In'")).firstMatch
            if login.waitForExistence(timeout: 3) {
                login.tap()
                sleep(4)
                shot("40-login-qr")
                for (index, mode) in [["手机验证码", "SMS Code"], ["Cookie 登录", "Cookie"]].enumerated() {
                    let segment = app.segmentedControls.buttons.matching(NSPredicate(format: "label IN %@", mode)).firstMatch
                    if segment.waitForExistence(timeout: 2) { segment.tap() }
                    sleep(1)
                    shot("41-login-\(index)")
                }
                let cancel = button(["取消", "Cancel"], in: app.buttons)
                if cancel.exists { cancel.tap() } else { app.swipeDown(velocity: .fast) }
                sleep(2)
            }
        }
        if steps.contains("login") {
            tapTab(["我的", "Library"])
            sleep(1)
            let login = app.cells.matching(NSPredicate(format: "label BEGINSWITH '登录账号' OR label BEGINSWITH 'Sign In'")).firstMatch
            if login.waitForExistence(timeout: 3) {
                login.tap()
                sleep(3)
                shot("03-login-sheet")
                app.swipeDown(velocity: .fast)
                sleep(2)
            }
        }
        if steps.contains("radio") {
            // A podcast's 播放全部 starts its episodes (#259).
            app.terminate()
            app.launchEnvironment["KUMONE_DEBUG_OPEN"] = "radio:\(ProcessInfo.processInfo.environment["KUMONE_RADIO"] ?? "794119441")"
            app.launch()
            let play = app.descendants(matching: .any)["radioPlayAll"].firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 20), "No 播放全部 on the podcast page")
            sleep(2)
            shot("50-radio-page")
            let mini = app.descendants(matching: .any)["mini-player-now-playing"].firstMatch
            let before = mini.exists ? mini.label : ""
            play.tap()
            sleep(6)
            shot("51-radio-playing")
            XCTAssertTrue(mini.waitForExistence(timeout: 10), "播放全部 did not start the podcast")
            XCTAssertNotEqual(mini.label, before, "播放全部 did not change what plays")
        }
        if steps.contains("push") {
            tapTab(["推荐", "Home"])
            sleep(2)
            // First recommended playlist card.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.33)).tap()
            sleep(4)
            shot("04-pushed-playlist")
            if steps.contains("play") {
                let playAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '播放全部' OR label BEGINSWITH 'Play All'")).firstMatch
                if playAll.waitForExistence(timeout: 5) {
                    playAll.tap()
                    sleep(6)
                }
                shot("05-playing-pushed")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(2)
            shot("06-home-mini-player")
        }
        if steps.contains("scroll") {
            app.swipeUp(velocity: .slow)
            sleep(2)
            shot("07-home-scrolled")
            app.swipeDown(velocity: .fast)
            sleep(1)
        }
        if steps.contains("shelves") {
            // Shelves never show a scroll indicator: fling each band of the
            // page sideways and capture it while it is still moving.
            func fling(_ name: String, rows: [CGFloat]) {
                for (index, dy) in rows.enumerated() {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: dy))
                        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: dy)),
                               withVelocity: .fast, thenHoldForDuration: 0)
                    shot("\(name)-\(index)")
                }
            }
            func open(_ link: String) {
                XCUIDevice.shared.system.open(URL(string: link)!)
                let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                let open = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "打开"])).firstMatch
                if open.waitForExistence(timeout: 5) { open.tap() }
                sleep(6)
            }
            tapTab(["推荐", "Home"])
            sleep(4)
            fling("60-shelf-home", rows: [0.4, 0.7])
            app.swipeUp(velocity: .slow)
            sleep(1)
            fling("61-shelf-home-lower", rows: [0.35, 0.65])
            tapTab(["精选", "Explore"])
            sleep(4)
            fling("62-shelf-explore", rows: [0.16, 0.2, 0.24])
            open("kumone://album/32311")
            for _ in 0..<3 { app.swipeUp(velocity: .fast) }
            sleep(2)
            fling("63-shelf-album", rows: [0.55, 0.7])
            open("kumone://artist/6452")
            app.swipeUp(velocity: .slow)
            sleep(2)
            fling("64-shelf-artist", rows: [0.35, 0.6])
            searchTour(query: "周杰伦", flingShelves: true)
        }
        if steps.contains("openurl") {
            // A kumone:// link opens the page it names (#160).
            XCUIDevice.shared.system.open(URL(string: "kumone://playlist/3778678")!)
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let open = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "打开"])).firstMatch
            if open.waitForExistence(timeout: 5) { open.tap() }
            sleep(6)
            shot("50-openurl-playlist")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(2)
        }
        if steps.contains("search") {
            searchTour(query: ProcessInfo.processInfo.environment["KUMONE_SEARCH_QUERY"] ?? "周杰伦")
        }
        if steps.contains("browse") {
            // Home to its end, an artist from 推荐歌手, its 全部歌曲, 精选's 排行榜.
            tapTab(["推荐", "Home"])
            sleep(3)
            shot("30-home-top")
            app.swipeUp(velocity: .slow)
            sleep(1)
            shot("31-home-middle")
            for _ in 0..<3 { app.swipeUp(velocity: .fast) }
            sleep(2)
            shot("32-home-bottom")
            let artist = app.collectionViews.firstMatch.cells.allElementsBoundByIndex.last
            if let artist, artist.exists, artist.isHittable {
                artist.tap()
                sleep(5)
                shot("33-artist")
                app.swipeUp(velocity: .slow)
                sleep(1)
                shot("34-artist-scrolled")
                app.swipeDown(velocity: .fast)
                sleep(1)
                let allSongs = app.buttons["artistAllSongs"]
                if allSongs.waitForExistence(timeout: 3) {
                    allSongs.tap()
                    sleep(5)
                    shot("35-artist-songs")
                    for _ in 0..<4 { app.swipeUp(velocity: .fast) }
                    sleep(4)
                    shot("36-artist-songs-paged")
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                    sleep(1)
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
                sleep(1)
            }
            tapTab(["精选", "Explore"])
            sleep(3)
            let charts = app.cells.matching(NSPredicate(format: "label IN %@", ["排行榜", "Charts"])).firstMatch
            if charts.waitForExistence(timeout: 3) {
                charts.tap()
                sleep(4)
                shot("37-explore-charts")
                let all = app.cells.matching(NSPredicate(format: "label IN %@", ["全部", "All"])).firstMatch
                if all.exists { all.tap(); sleep(3) }
            }
            tapTab(["漫游", "Radio"])
            sleep(2)
            shot("38-fm")
        }
        if steps.contains("ipad") {
            let sidebarExplore = app.cells.matching(NSPredicate(format: "label IN %@", ["精选", "Explore"])).firstMatch
            if sidebarExplore.waitForExistence(timeout: 3) { sidebarExplore.tap() }
            sleep(3)
            shot("20-ipad-explore")
            let sidebarHome = app.cells.matching(NSPredicate(format: "label IN %@", ["推荐", "Home"])).firstMatch
            if sidebarHome.exists { sidebarHome.tap() }
            sleep(2)
            let settings = app.buttons.matching(NSPredicate(format: "label IN %@", ["设置", "Settings"])).firstMatch
            if settings.waitForExistence(timeout: 3) {
                settings.tap()
                sleep(2)
                shot("21-ipad-settings")
                let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["完成", "Done"])).firstMatch
                if done.exists { done.tap() } else { app.swipeDown(velocity: .fast) }
                sleep(2)
            }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.22)).tap()
            sleep(4)
            shot("22-ipad-pushed")
            let playAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '播放全部' OR label BEGINSWITH 'Play All'")).firstMatch
            if playAll.waitForExistence(timeout: 5) { playAll.tap(); sleep(6) }
            shot("23-ipad-playing")
            // The player bar's artwork opens Now Playing.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.335, dy: 0.945)).tap()
            sleep(3)
            shot("24-ipad-now-playing")
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 260)),
                        withVelocity: .slow, thenHoldForDuration: 6)
            sleep(2)
            shot("25-ipad-after-pull")
        }
        if steps.contains("edge") {
            let mini = app.descendants(matching: .any)["mini-player-now-playing"].firstMatch
            guard mini.waitForExistence(timeout: 5) else { return }
            mini.tap()
            sleep(3)
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 2, dy: 0))
            edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 240, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 7)
            sleep(2)
            shot("10-after-edge-swipe")
        }
        if steps.contains("nowplaying") {
            let mini = app.descendants(matching: .any)["mini-player-now-playing"].firstMatch
            guard mini.waitForExistence(timeout: 5) else { shot("08-no-mini-player"); return }
            mini.tap()
            sleep(3)
            shot("08-now-playing")
            // Pull down from the middle of the page, hold (the host captures
            // the screen meanwhile), then let go past the threshold.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)),
                        withVelocity: .slow, thenHoldForDuration: 7)
            sleep(2)
            shot("09-after-pull-down")
            mini.tap()
            sleep(3)
            // Left-edge swipe.
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 2, dy: 0))
            edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 240, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 7)
            sleep(2)
            shot("10-after-edge-swipe")
            mini.tap()
            sleep(3)
            // A short pull snaps back.
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 60)),
                        withVelocity: .slow, thenHoldForDuration: 0.5)
            sleep(2)
            shot("11-short-pull-snapped-back")
        }
    }

    /// The search page: empty state, suggestions while typing, results by
    /// tab, then a song's comments, their order, a reply thread and the
    /// share picture.
    private func searchTour(query: String, flingShelves: Bool = false) {
        if app.tabBars.count > 0 || app.buttons.matching(NSPredicate(format: "label IN %@", ["搜索", "Search"])).count > 0 {
            tapTab(["搜索", "Search"])
        }
        sleep(3)
        shot("30-search-empty")
        let field = app.searchFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { shot("30-no-search-field"); return }
        field.tap()
        field.typeText(query)
        sleep(4)
        shot("31-search-suggestions")
        field.typeText("\n")
        sleep(6)
        shot("32-search-all")
        if flingShelves {
            // 综合's artist and album shelves, mid-fling.
            for (index, dy) in [0.3, 0.45, 0.6, 0.75].enumerated() {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: dy))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: dy)),
                           withVelocity: .fast, thenHoldForDuration: 0)
                shot("65-shelf-search-\(index)")
            }
            return
        }
        app.swipeUp(velocity: .slow)
        sleep(2)
        shot("32b-search-all-scrolled")
        app.swipeDown(velocity: .fast)
        sleep(1)
        let picker = app.segmentedControls["searchTabPicker"]
        // Back at the top, the picker clear of the navigation bar.
        for _ in 0..<2 where picker.exists && !picker.buttons.element(boundBy: 4).isHittable {
            app.swipeDown(velocity: .fast)
            sleep(1)
        }
        if picker.waitForExistence(timeout: 3), picker.buttons.element(boundBy: 4).isHittable {
            picker.buttons.element(boundBy: 4).tap()
            sleep(5)
            shot("33-search-playlists")
            picker.buttons.element(boundBy: 1).tap()
            sleep(5)
            shot("34-search-songs")
        }
        let row = app.collectionViews["searchResults"].cells.element(boundBy: 1)
        guard row.waitForExistence(timeout: 5) else { return }
        row.press(forDuration: 1.2)
        sleep(2)
        shot("35-song-menu")
        let comments = app.buttons.matching(NSPredicate(format: "label IN %@", ["查看评论", "View Comments"])).firstMatch
        guard comments.waitForExistence(timeout: 3) else { return }
        comments.tap()
        sleep(6)
        shot("36-comments-medium")
        // Drag the sheet's grabber up to the large detent.
        let grabber = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.485))
        grabber.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
        sleep(3)
        shot("37-comments-large")
        let sort = app.segmentedControls["songCommentsSort"]
        if sort.waitForExistence(timeout: 3) {
            sort.buttons.element(boundBy: 1).tap()
            sleep(5)
            shot("38-comments-hot")
        }
        let replies = app.buttons["songCommentRepliesButton"].firstMatch
        if replies.waitForExistence(timeout: 5) {
            replies.tap()
            sleep(5)
            shot("39-comment-floor")
            let back = app.buttons["commentFloorBack"].firstMatch
            if back.exists { back.tap(); sleep(2) }
        }
        let comment = app.cells["songCommentRow"].firstMatch
        if comment.waitForExistence(timeout: 3) {
            comment.press(forDuration: 1.2)
            sleep(2)
            let share = app.buttons.matching(NSPredicate(format: "label IN %@", ["分享评论", "Share Comment"])).firstMatch
            if share.waitForExistence(timeout: 3) {
                share.tap()
                sleep(6)
                shot("40-comment-share")
                app.swipeDown(velocity: .fast)
                sleep(2)
            }
        }
        // Leave the comments sheet, so later steps see the tabs.
        // The share sheet's own Close may still be on its way out: close
        // until the comments sheet itself is gone.
        let sheet = app.descendants(matching: .any)["songCommentsSheet"]
        for _ in 0..<3 where sheet.exists {
            let close = sheet.buttons.matching(NSPredicate(format: "label IN %@", ["关闭", "Close"])).firstMatch
            if close.exists, close.isHittable { close.tap() } else { app.swipeDown(velocity: .fast) }
            sleep(2)
        }
    }

    /// A fresh simulator first asks two sums; answer them from the labels.
    private func answerFirstLaunchGate() {
        let fields = app.textFields.allElementsBoundByIndex
        guard fields.count >= 2 else { return }
        // Prompts read "a + b = ?", "a − b = ?", "a × b (+ c) = ?" or "a ÷ b = ?".
        let sums = app.staticTexts.allElementsBoundByIndex.map(\.label).compactMap { label -> Int? in
            let parts = label.split(separator: " ").map(String.init)
            guard parts.count >= 3, let a = Int(parts[0]), let b = Int(parts[2]) else { return nil }
            var value: Int
            switch parts[1] {
            case "+": value = a + b
            case "-", "−", "–": value = a - b
            case "×": value = a * b
            case "÷": value = b == 0 ? 0 : a / b
            default: return nil
            }
            if parts.count >= 5, parts[3] == "+", let c = Int(parts[4]) { value += c }
            return value
        }
        for (field, answer) in zip(fields, sums) {
            field.tap()
            field.typeText(String(answer))
        }
        let start = app.buttons.matching(NSPredicate(format: "label IN %@", ["开始使用", "Get Started"])).firstMatch
        if start.waitForExistence(timeout: 2) { start.tap() }
        sleep(5)
    }

    /// The native Now Playing page, opened by the DEBUG launch hooks so it
    /// needs no taps to get a song going (`NowPlayingDebugHooks`). Mode from
    /// `TEST_RUNNER_KUMONE_NP_MODE` (immersive by default). Mid-drag frames
    /// are for the host to capture (`xcrun simctl io … screenshot`) during
    /// the holds.
    func nowPlayingTour() throws {
        let environment = ProcessInfo.processInfo.environment
        let mode = environment["KUMONE_NP_MODE"] ?? "immersive"
        app.launchEnvironment["KUMONE_DEBUG_PLAY"] = environment["KUMONE_NP_PLAY"] ?? "album:32311"
        app.launchEnvironment["KUMONE_DEBUG_NOWPLAYING"] = "1"
        app.launchEnvironment["KUMONE_DEBUG_SEEK"] = environment["KUMONE_NP_SEEK"] ?? "95"
        app.launchArguments += ["-settings.nowPlayingMode", mode, "-settings.autoCheckUpdates", "<false/>",
                                "-settings.landscapeNowPlayingStyle", environment["KUMONE_NP_LANDSCAPE"] ?? "immersive"]
        app.launch()
        let page = app.descendants(matching: .any)["nowPlayingPage"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30), "Now Playing did not open")
        sleep(6)
        shot("30-np-\(mode)")

        // Lyrics (immersive opens on them; the others have a toggle).
        let lyricsToggle = app.buttons.matching(NSPredicate(format: "label IN %@", ["显示歌词", "Show Lyrics"])).firstMatch
        if mode != "immersive", lyricsToggle.exists, lyricsToggle.isHittable {
            lyricsToggle.tap()
        } else if mode == "minimal" {
            app.descendants(matching: .any)["immersiveArtwork"].firstMatch.tap()
        }
        sleep(2)
        shot("31-np-\(mode)-lyrics")
        let lyrics = app.scrollViews["syncedLyricsScroll"].firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5), "No lyrics list")

        // A scroll by hand holds the follow for three seconds.
        lyrics.swipeUp(velocity: .slow)
        sleep(1)
        shot("32-np-\(mode)-scrolled")
        sleep(4)
        shot("33-np-\(mode)-resumed")

        // A swipe left over the lyrics pages over to the comments (#257);
        // mid-swipe frames are for the host to capture during the hold.
        let lyricsCenter = lyrics.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        lyricsCenter.press(forDuration: 0.05, thenDragTo: lyricsCenter.withOffset(CGVector(dx: -160, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 3)
        sleep(1)
        lyrics.swipeLeft()
        sleep(4)
        shot("33a-np-\(mode)-comments")
        app.swipeUp(velocity: .slow)
        sleep(2)
        shot("33b-np-\(mode)-comments-scrolled")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        sleep(2)
        shot("33c-np-\(mode)-back-to-lyrics")

        // The queue from the lyrics page (#187).
        let queue = app.buttons.matching(NSPredicate(format: "identifier IN %@",
                                                     ["nowPlayingQueueButton", "immersivePlaylistButton"]))
            .allElementsBoundByIndex.first { $0.isHittable }
        if let queue {
            queue.tap()
            sleep(2)
            shot("34-np-\(mode)-queue")
            if mode == "minimal" {
                // A tap on the page behind the half sheet closes it.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            } else {
                queue.tap()
            }
            sleep(2)
        }

        // Landscape: the karaoke page (or the classic two columns).
        if environment["KUMONE_NP_ROTATE"] == "1" {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(3)
            shot("37-np-landscape")
            XCUIDevice.shared.orientation = .portrait
            sleep(3)
        }

        // A drag over lyrics that are not at their top scrolls them; the
        // card stays put (the host captures the frames during the hold).
        let middle = lyrics.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 120)),
                     withVelocity: .slow, thenHoldForDuration: 4)
        sleep(2)
        shot("35-np-\(mode)-lyrics-dragged")

        // Back to the cover, then pull down over it: the card follows the
        // finger (#215 — the cover area used to refuse the pull).
        let cover = app.buttons.matching(NSPredicate(format: "label IN %@", ["显示封面", "Show Cover", "Show Artwork"])).firstMatch
        if cover.exists, cover.isHittable {
            cover.tap()
        } else if mode == "minimal" {
            lyrics.tap()
        }
        sleep(2)
        shot("36-np-\(mode)-cover")
        let artwork = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        artwork.press(forDuration: 0.05, thenDragTo: artwork.withOffset(CGVector(dx: 0, dy: 300)),
                      withVelocity: .slow, thenHoldForDuration: 6)
        sleep(2)
        shot("38-np-\(mode)-dismissed")
    }

    /// Settings sheet top to bottom, a custom source imported from pasted
    /// text and its detail/log pages, storage, and the tab-bar switches.
    private func settingsTour() throws {
        tapTab(["我的", "Library"])
        sleep(1)
        let settings = button(["设置", "Settings"], in: app.navigationBars)
        guard settings.waitForExistence(timeout: 3) else { shot("30-no-settings"); return }
        settings.tap()
        sleep(2)
        shot("30-settings-top")
        let list = app.collectionViews.firstMatch
        for index in 1...6 {
            list.swipeUp(velocity: .slow)
            sleep(1)
            shot("31-settings-scroll-\(index)")
        }
        // Back up to 音源 (slowly: a fast swipe down at the top dismisses
        // the sheet): import a source from pasted text.
        let importButton = app.buttons["settingsImportSource"]
        var attempts = 0
        while !importButton.isHittable, attempts < 10 { list.swipeDown(velocity: .slow); attempts += 1 }
        if importButton.exists {
            shot("32-import-row")
            importButton.tap()
            sleep(1)
            shot("32-import-menu")
            // A menu item is a button itself, not inside one.
            let paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["粘贴脚本导入…", "Paste Script…"])).firstMatch
            if paste.waitForExistence(timeout: 2) {
                paste.tap()
                sleep(2)
                let text = app.textViews.firstMatch
                text.tap()
                text.typeText("/**\n * @name Tour Source\n * @version 1.2.0\n * @author Kumone\n * @description A source for screenshots\n * @homepage https://example.com\n */\nconsole.log('hello from the tour')\n")
                sleep(1)
                shot("33-script-editor")
                button(["导入", "Import"], in: app.navigationBars).tap()
                sleep(4)
                shot("34-sources-after-import")
                let row = app.cells.containing(NSPredicate(format: "label CONTAINS 'Tour Source'")).firstMatch
                if row.waitForExistence(timeout: 3) {
                    row.tap()
                    sleep(2)
                    shot("35-source-detail")
                    let test = app.cells.matching(NSPredicate(format: "label IN %@", ["测试", "Test"])).firstMatch
                    if test.exists { test.tap(); sleep(5); shot("36-source-tested") }
                    let log = app.cells.matching(NSPredicate(format: "label IN %@", ["诊断日志", "Diagnostics Log"])).firstMatch
                    if log.exists {
                        log.tap()
                        sleep(2)
                        shot("37-source-log")
                        app.navigationBars.buttons.element(boundBy: 0).tap()
                        sleep(1)
                    }
                    app.collectionViews.firstMatch.swipeUp()
                    sleep(1)
                    shot("38-source-detail-bottom")
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                    sleep(1)
                }
            }
        }
        // Storage.
        let storage = app.cells.matching(NSPredicate(format: "label BEGINSWITH '存储空间' OR label BEGINSWITH 'Storage'")).firstMatch
        attempts = 0
        while !storage.isHittable, attempts < 8 { list.swipeUp(velocity: .slow); attempts += 1 }
        if storage.exists {
            storage.tap()
            sleep(4)
            shot("39-storage")
            app.collectionViews.firstMatch.swipeUp()
            sleep(1)
            shot("39-storage-bottom")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }
        // Search off: it moves to a button on 推荐.
        let searchSwitch = app.switches.matching(NSPredicate(format: "label IN %@", ["搜索", "Search"])).firstMatch
        attempts = 0
        while !searchSwitch.isHittable, attempts < 8 { list.swipeUp(velocity: .slow); attempts += 1 }
        if searchSwitch.exists {
            searchSwitch.tap()
            let fm = app.switches.matching(NSPredicate(format: "label IN %@", ["漫游", "Radio"])).firstMatch
            if fm.exists { fm.tap() }
            sleep(1)
            shot("42-tabs-switched")
            let done = button(["完成", "Done"], in: app.navigationBars)
            if done.exists { done.tap() }
            sleep(2)
            tapTab(["推荐", "Home"])
            sleep(2)
            shot("43-home-search-button")
            let magnifier = app.buttons["home-search-button"]
            if magnifier.exists { magnifier.tap(); sleep(2); shot("44-search-pushed"); app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }
            // Restore.
            tapTab(["我的", "Library"])
            sleep(1)
            settings.tap()
            sleep(2)
            attempts = 0
            while !searchSwitch.isHittable, attempts < 8 { list.swipeUp(velocity: .slow); attempts += 1 }
            searchSwitch.tap()
            if fm.exists { fm.tap() }
            sleep(1)
        }
        let done = button(["完成", "Done"], in: app.navigationBars)
        if done.exists { done.tap() }
        sleep(2)
        shot("45-tabs-restored")
    }

    private func tapTab(_ labels: [String]) {
        let predicate = NSPredicate(format: "label IN %@", labels)
        let candidates = [app.tabBars.buttons.matching(predicate).firstMatch,
                          app.buttons.matching(predicate).firstMatch,
                          app.otherElements.matching(predicate).firstMatch]
        for element in candidates where element.exists && element.isHittable {
            element.tap()
            return
        }
        // iOS 26 with the search tab active collapses the tab bar into one
        // button; tapping it brings the tabs back.
        let collapsed = app.tabBars.buttons.firstMatch
        if collapsed.exists {
            collapsed.tap()
            sleep(1)
            for element in candidates where element.exists && element.isHittable {
                element.tap()
                return
            }
        }
        app.descendants(matching: .any).matching(predicate).firstMatch.tap()
    }

    private func button(_ labels: [String], in query: XCUIElementQuery) -> XCUIElement {
        query.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", labels)).firstMatch
    }

    private func shot(_ name: String) {
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        // A busy host can time out XCUIScreen; `KUMONE_HOST_SHOTS=1` asks the
        // host instead (it watches for `<name>.request` and writes the PNG
        // with `simctl io screenshot`).
        if ProcessInfo.processInfo.environment["KUMONE_HOST_SHOTS"] == "1" {
            let request = URL(fileURLWithPath: directory).appendingPathComponent("\(name).request")
            try? Data().write(to: request)
            let deadline = Date().addingTimeInterval(120)
            while !FileManager.default.fileExists(atPath: url.path), Date() < deadline { usleep(200_000) }
            return
        }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
