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
        app.launch()
        sleep(6)
        let steps = Set(steps.split(separator: ",").map(String.init))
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
        // Back to the top: import a source from pasted text.
        for _ in 0..<8 { list.swipeDown(velocity: .fast) }
        let importButton = app.buttons["settingsImportSource"]
        var attempts = 0
        while !importButton.isHittable, attempts < 6 { list.swipeUp(velocity: .slow); attempts += 1 }
        if importButton.exists {
            importButton.tap()
            sleep(1)
            shot("32-import-menu")
            let paste = button(["粘贴脚本导入…", "Paste Script…"], in: app.buttons)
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
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
