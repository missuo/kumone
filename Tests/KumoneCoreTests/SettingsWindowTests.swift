#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import KumoneCore

@Suite("Settings window panes", .serialized)
@MainActor
struct SettingsWindowTests {
    private func settle(_ window: NSWindow) async {
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
    }

    @Test func togglingSourcesRefitsWindowHeightAndKeepsTopEdgeAnchored() async throws {
        _ = NSApplication.shared
        let settings = SettingsManager.shared
        let savedUnblock = settings.enableUnblock
        let savedPane = UserDefaults.standard.string(forKey: "macOSSettingsPane")
        defer {
            settings.enableUnblock = savedUnblock
            if let savedPane { UserDefaults.standard.set(savedPane, forKey: "macOSSettingsPane") }
            else { UserDefaults.standard.removeObject(forKey: "macOSSettingsPane") }
        }

        settings.enableUnblock = false
        let controller = SettingsWindowController()
        let window = try #require(controller.window)
        controller.navigation.select(.sources)
        await settle(window)

        let collapsedHeight = window.contentRect(forFrameRect: window.frame).height
        let topEdge = window.frame.maxY

        settings.enableUnblock = true
        await settle(window)

        let expandedHeight = window.contentRect(forFrameRect: window.frame).height
        #expect(expandedHeight > collapsedHeight)
        #expect(abs(window.frame.maxY - topEdge) <= 1)

        settings.enableUnblock = false
        await settle(window)

        let shrunkHeight = window.contentRect(forFrameRect: window.frame).height
        #expect(shrunkHeight == collapsedHeight)
        #expect(abs(window.frame.maxY - topEdge) <= 1)
    }

    @Test func togglingAutoMixRefitsPlaybackPaneHeight() async throws {
        _ = NSApplication.shared
        let settings = SettingsManager.shared
        let savedAutoMix = settings.automixEnabled
        let savedPane = UserDefaults.standard.string(forKey: "macOSSettingsPane")
        defer {
            settings.automixEnabled = savedAutoMix
            if let savedPane { UserDefaults.standard.set(savedPane, forKey: "macOSSettingsPane") }
            else { UserDefaults.standard.removeObject(forKey: "macOSSettingsPane") }
        }

        settings.automixEnabled = false
        let controller = SettingsWindowController()
        let window = try #require(controller.window)
        controller.navigation.select(.playback)
        await settle(window)

        let collapsedHeight = window.contentRect(forFrameRect: window.frame).height
        let topEdge = window.frame.maxY

        settings.automixEnabled = true
        await settle(window)

        let expandedHeight = window.contentRect(forFrameRect: window.frame).height
        #expect(expandedHeight > collapsedHeight)
        #expect(abs(window.frame.maxY - topEdge) <= 1)

        settings.automixEnabled = false
        await settle(window)

        let shrunkHeight = window.contentRect(forFrameRect: window.frame).height
        #expect(shrunkHeight == collapsedHeight)
        #expect(abs(window.frame.maxY - topEdge) <= 1)
    }

    @Test func inactivePaneChangesDoNotResizeCurrentPane() async throws {
        _ = NSApplication.shared
        let settings = SettingsManager.shared
        let savedUnblock = settings.enableUnblock
        let savedPane = UserDefaults.standard.string(forKey: "macOSSettingsPane")
        defer {
            settings.enableUnblock = savedUnblock
            if let savedPane { UserDefaults.standard.set(savedPane, forKey: "macOSSettingsPane") }
            else { UserDefaults.standard.removeObject(forKey: "macOSSettingsPane") }
        }

        settings.enableUnblock = false
        let controller = SettingsWindowController()
        let window = try #require(controller.window)
        controller.navigation.select(.sources)
        await settle(window)

        controller.navigation.select(.general)
        await settle(window)
        let generalHeight = window.contentRect(forFrameRect: window.frame).height

        settings.enableUnblock = true
        await settle(window)
        #expect(window.contentRect(forFrameRect: window.frame).height == generalHeight)
    }

    @Test func hiddenAudioSourcesSectionStaysHiddenAcrossBoxRefresh() {
        _ = NSApplication.shared
        let sources = AudioSourcesSettingsSection { _ in }
        sources.setShown(false)
        #expect(sources.section.isHidden)
        sources.section.box.rowsDidChange()
        #expect(sources.section.isHidden)

        sources.setShown(true)
        #expect(!sources.section.isHidden)
    }
}
#endif
