import Foundation
import Testing
@testable import KumoneCore

// The hot-search switch (#101) and the lyrics text size (#187). The edits
// to the shared settings are put back afterwards.
@Suite("Display settings", .serialized)
@MainActor
struct DisplaySettingsTests {
    @Test func lyricsFontScaleStaysWithinItsRange() {
        #expect(SettingsManager.normalizedLyricsFontScale(1) == 1)
        #expect(SettingsManager.normalizedLyricsFontScale(1.25) == 1.25)
        #expect(SettingsManager.normalizedLyricsFontScale(0.1) == SettingsManager.lyricsFontScaleRange.lowerBound)
        #expect(SettingsManager.normalizedLyricsFontScale(9) == SettingsManager.lyricsFontScaleRange.upperBound)
        #expect(SettingsManager.normalizedLyricsFontScale(.nan) == 1)
        #expect(SettingsManager.normalizedLyricsFontScale(.infinity) == 1)
        #expect(SettingsManager.lyricsFontScaleRange.contains(1))
    }

    @Test func lyricsFontScaleIsClampedAndKept() {
        let settings = SettingsManager.shared
        let original = settings.lyricsFontScale
        let stored = UserDefaults.standard.object(forKey: SettingsManager.Keys.lyricsFontScale)
        defer {
            settings.lyricsFontScale = original
            UserDefaults.standard.set(stored, forKey: SettingsManager.Keys.lyricsFontScale)
        }

        settings.lyricsFontScale = 1.2
        #expect(settings.lyricsFontScale == 1.2)
        #expect(UserDefaults.standard.double(forKey: SettingsManager.Keys.lyricsFontScale) == 1.2)

        settings.lyricsFontScale = 5
        #expect(settings.lyricsFontScale == SettingsManager.lyricsFontScaleRange.upperBound)
        #expect(UserDefaults.standard.double(forKey: SettingsManager.Keys.lyricsFontScale)
                == SettingsManager.lyricsFontScaleRange.upperBound)
    }

    @Test func hotSearchCanBeHidden() {
        let settings = SettingsManager.shared
        let original = settings.showHotSearch
        let stored = UserDefaults.standard.object(forKey: SettingsManager.Keys.showHotSearch)
        defer {
            settings.showHotSearch = original
            UserDefaults.standard.set(stored, forKey: SettingsManager.Keys.showHotSearch)
        }

        settings.showHotSearch = false
        #expect(UserDefaults.standard.object(forKey: SettingsManager.Keys.showHotSearch) as? Bool == false)
        settings.showHotSearch = true
        #expect(UserDefaults.standard.object(forKey: SettingsManager.Keys.showHotSearch) as? Bool == true)
    }
}
