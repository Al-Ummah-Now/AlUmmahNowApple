import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNFeatures

@MainActor
struct IslamicPreferencesTests {
    /// Qibla, the Hijri date and Ramadan mode come on with the master switch; the rest waits for the viewer.
    @Test func defaults() throws {
        let name = "IslamicPreferencesTests.defaults"
        let store = try #require(UserDefaults(suiteName: name))
        store.removePersistentDomain(forName: name)
        let preferences = IslamicPreferences(defaults: store)
        #expect(!preferences.enabled)
        #expect(preferences.qibla && preferences.hijri && preferences.ramadanMode)
        #expect(preferences.reminders.isEmpty && !preferences.pauseAtPrayer)
        preferences.ramadanMode = false
        #expect(!IslamicPreferences(defaults: store).ramadanMode)
        store.removePersistentDomain(forName: name)
    }

    @Test func theQiblaIsInWordsInArabic() {
        #expect(DisplayFormat.degrees(136, L10n(.en)) == "136°")
        #expect(DisplayFormat.degrees(136, L10n(.ar)).contains("درجة"))
        #expect(!DisplayFormat.degrees(136, L10n(.ar)).contains("°"))
    }
}
