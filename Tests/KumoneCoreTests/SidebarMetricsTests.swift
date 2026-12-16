import Foundation
import Testing
@testable import KumoneCore

@Suite("Sidebar metrics")
struct SidebarMetricsTests {
    @Test func floatingGlassIsLimitedToMacOS26() {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let usesFloatingGlass = major == 26
        #expect(SidebarMetrics.usesFloatingGlass == usesFloatingGlass)
        #expect(SidebarMetrics.inset == (usesFloatingGlass ? 8 : 0))
        #expect(SidebarMetrics.panelRadius == (usesFloatingGlass ? 16 : 0))
        #expect(SidebarMetrics.span == Theme.Layout.sidebarWidth + 2 * SidebarMetrics.inset)
    }
}
