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
        let tour = ShellTour(app: XCUIApplication(), directory: directory)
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
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
