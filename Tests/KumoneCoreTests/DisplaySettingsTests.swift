import Foundation
import Testing
@testable import KumoneCore

// The edits to the shared settings are put back afterwards.
@Suite("Display settings", .serialized)
@MainActor
struct DisplaySettingsTests {
    @Test func languageOverridesAreLocalAndReversible() throws {
        let domain = "KumoneLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        #expect(AppLanguage.load(from: defaults, domain: domain) == .system)
        for (language, identifier) in [(AppLanguage.english, "en"), (.simplifiedChinese, "zh-Hans")] {
            language.save(to: defaults)
            #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String] == [identifier])
            #expect(AppLanguage.load(from: defaults, domain: domain) == language)
        }

        AppLanguage.system.save(to: defaults)
        #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] == nil)
        #expect(AppLanguage.load(from: defaults, domain: domain) == .system)
    }

    @Test func languageRecognizesRegionalOverrides() throws {
        let domain = "KumoneLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        defaults.set(["en-GB", "zh-Hans"], forKey: "AppleLanguages")
        #expect(AppLanguage.load(from: defaults, domain: domain) == .english)
        defaults.set(["zh-Hans-CN"], forKey: "AppleLanguages")
        #expect(AppLanguage.load(from: defaults, domain: domain) == .simplifiedChinese)
        defaults.set(["fr"], forKey: "AppleLanguages")
        #expect(AppLanguage.load(from: defaults, domain: domain) == .system)
    }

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
