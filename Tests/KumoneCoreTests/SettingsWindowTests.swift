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

    private func makeToggleableSection(height: CGFloat = 100) -> (section: FormSection, row: FormRow) {
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.heightAnchor.constraint(equalToConstant: height).isActive = true
        let section = FormSection()
        let row = FormRow(content: content)
        section.add(row)
        row.isHidden = true
        return (section, row)
    }

    @Test func togglingPaneRowsRefitsWindowHeightAndKeepsTopEdgeAnchored() async throws {
        _ = NSApplication.shared
        let savedPane = UserDefaults.standard.string(forKey: "macOSSettingsPane")
        defer {
            if let savedPane { UserDefaults.standard.set(savedPane, forKey: "macOSSettingsPane") }
            else { UserDefaults.standard.removeObject(forKey: "macOSSettingsPane") }
        }

        let controller = SettingsWindowController()
        let window = try #require(controller.window)
        controller.navigation.select(.general)
        let form = try #require(controller.navigation.topPage.view as? FormScrollView)
        let extra = makeToggleableSection()
        form.add(extra.section)
        await settle(window)

        let collapsedHeight = window.contentRect(forFrameRect: window.frame).height
        let topEdge = window.frame.maxY

        extra.row.isHidden = false
        await settle(window)

        let expandedHeight = window.contentRect(forFrameRect: window.frame).height
        #expect(expandedHeight > collapsedHeight)
        #expect(abs(window.frame.maxY - topEdge) <= 1)

        extra.row.isHidden = true
        await settle(window)

        let shrunkHeight = window.contentRect(forFrameRect: window.frame).height
        #expect(shrunkHeight == collapsedHeight)
        #expect(abs(window.frame.maxY - topEdge) <= 1)
    }

    @Test func inactivePaneChangesDoNotResizeCurrentPane() async throws {
        _ = NSApplication.shared
        let savedPane = UserDefaults.standard.string(forKey: "macOSSettingsPane")
        defer {
            if let savedPane { UserDefaults.standard.set(savedPane, forKey: "macOSSettingsPane") }
            else { UserDefaults.standard.removeObject(forKey: "macOSSettingsPane") }
        }

        let controller = SettingsWindowController()
        let window = try #require(controller.window)
        controller.navigation.select(.general)
        let generalForm = try #require(controller.navigation.topPage.view as? FormScrollView)
        let extra = makeToggleableSection()
        generalForm.add(extra.section)
        await settle(window)

        controller.navigation.select(.lyrics)
        await settle(window)
        let lyricsHeight = window.contentRect(forFrameRect: window.frame).height

        extra.row.isHidden = false
        generalForm.layoutSubtreeIfNeeded()
        await settle(window)
        #expect(window.contentRect(forFrameRect: window.frame).height == lyricsHeight)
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
