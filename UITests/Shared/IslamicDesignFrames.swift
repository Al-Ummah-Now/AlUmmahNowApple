import XCTest

/// The Islamic features design frames (E21, owner request 2026-12-20): the settings section, the Home prayer strip,
/// today's prayer times with the Qibla, the Time for salah card, the Hijri date on a video page and the Ramadan rail,
/// in the real shell on fixtures (Cairo, 12 December 2026, the clock at 2:00 PM). Dark, plus Settings on in light.
/// Run with Actions → Store screenshots, `test: testIslamicDesignFrames`.
@MainActor
enum IslamicDesignFrames {
    /// Every Islamic switch on, the city chosen, and the opt-in parts a viewer turned on.
    private static let on = state(enabled: true)

    private static func state(enabled: Bool) -> [String] {
        [
            "-AUNFixtureIslamic", "YES", "-AUNIslamicEnabled", enabled ? "YES" : "NO", "-AUNIslamicCity", "eg-cairo",
            "-AUNIslamicPause", "YES", "-AUNIslamicRamadan", "YES", "-AUNIslamicReminders", "fajr,maghrib",
            "-AUNIslamicQibla", "YES", "-AUNIslamicHijri", "YES", "-AUNIslamicHijriShift", "0", "-AUNIslamicAsr", "standard",
        ]
    }

    /// The khutbah, published 33 days before the run, inside the fixture's Hijri months.
    private static let video = "fixture-1"

    static func record(_ test: XCTestCase, language: String) {
        let dark = "dark"
        moreEntry(test, language)
        settings(test, .init(language: language, theme: dark, index: 80, name: "settings-off"), enabled: false)
        settings(test, .init(language: language, theme: dark, index: 81, name: "settings-on"), enabled: true)
        settings(test, .init(language: language, theme: dark, index: 82, name: "settings-on-lower"), enabled: true, lower: true)
        settings(test, .init(language: language, theme: "light", index: 83, name: "settings-on"), enabled: true)
        homeStrip(test, language)
        prayerTimes(test, language)
        salahCard(test, language)
        #if !os(tvOS)
            hijriDate(test, language)
        #endif
        ramadanRail(test, language)
    }

    private static func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private static func wait(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(element(app, id).waitForExistence(timeout: 30), app.debugDescription)
    }

    /// More, with the Islamic features row beside the account's settings.
    private static func moreEntry(_ test: XCTestCase, _ language: String) {
        let app = StoreScreenshot.launch(language, "dark", extra: on + ["-AUNReviewDestination", "more"])
        wait(app, "viewer-islamic")
        #if os(tvOS)
            focus(element(app, "viewer-islamic"), in: app)
        #endif
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 79, name: "more-entry"))
        app.terminate()
    }

    private static func settings(_ test: XCTestCase, _ shot: StoreScreenshot.Shot, enabled: Bool, lower: Bool = false) {
        var extra = state(enabled: enabled) + ["-AUNReviewDestination", "more", "-AUNOpenIslamic", "settings"]
        if lower { extra += ["-AUNIslamicScroll", "bottom"] }
        let app = StoreScreenshot.launch(shot.language, shot.theme, extra: extra)
        // Scrolled down on a phone, the master switch has left the list, so wait on what the frame shows.
        if lower {
            wait(app, "islamic-ramadan-toggle")
            #if os(macOS)
                // A Mac list holds its rows before they scroll into view.
                let shown = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "hittable == true"), object: element(app, "islamic-ramadan-toggle"))
                XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 30), .completed)
            #endif
        } else {
            wait(app, "islamic-master")
            if enabled { wait(app, "islamic-use-location") }
        }
        StoreScreenshot.capture(app, test, shot)
        app.terminate()
    }

    private static func homeStrip(_ test: XCTestCase, _ language: String) {
        let app = StoreScreenshot.launch(language, "dark", extra: on + ["-AUNReviewDestination", "home"])
        wait(app, "prayer-strip")
        #if os(tvOS)
            // Up from the hero, which takes focus first: the strip in its focused state.
            focus(element(app, "prayer-strip"), in: app)
        #endif
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 84, name: "home-strip"))
        app.terminate()
    }

    private static func prayerTimes(_ test: XCTestCase, _ language: String) {
        let app = StoreScreenshot.launch(
            language, "dark", extra: on + ["-AUNReviewDestination", "home", "-AUNOpenIslamic", "prayer"])
        wait(app, "prayer-row-asr")
        #if os(tvOS)
            // The next prayer, focused.
            focus(element(app, "prayer-row-asr"), in: app)
        #endif
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 85, name: "prayer-times"))
        app.terminate()
    }

    private static func salahCard(_ test: XCTestCase, _ language: String) {
        let app = StoreScreenshot.launch(language, "dark", extra: on + openVideo + ["-AUNIslamicSalah", "maghrib"])
        wait(app, "salah-resume-later")
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 86, name: "salah-card"))
        #if os(tvOS)
            focus(element(app, "salah-resume-later"), in: app)
            XCUIRemote.shared.press(.select)
        #else
            let later = element(app, "salah-resume-later")
            #if os(macOS)
                later.click()
            #else
                later.tap()
            #endif
        #endif
        // Still paused, with its place kept and the player's Resume button.
        wait(app, "salah-resume")
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 89, name: "salah-resume"))
        app.terminate()
    }

    private static func hijriDate(_ test: XCTestCase, _ language: String) {
        let app = StoreScreenshot.launch(language, "dark", extra: on + openVideo)
        wait(app, "watch-date")
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 87, name: "hijri-date"))
        app.terminate()
    }

    private static func ramadanRail(_ test: XCTestCase, _ language: String) {
        #if os(tvOS)
            let app = StoreScreenshot.launch(language, "dark", extra: on + ["-AUNReviewDestination", "home"])
            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-ramadan-")).firstMatch
            focus(card, in: app)
        #else
            let app = StoreScreenshot.launch(
                language, "dark", extra: on + ["-AUNReviewDestination", "home", "-AUNScrollTo", "rail-ramadan"])
            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-ramadan-")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 30), app.debugDescription)
        #endif
        StoreScreenshot.capture(app, test, .init(language: language, theme: "dark", index: 88, name: "ramadan-rail"))
        app.terminate()
    }

    private static var openVideo: [String] {
        #if os(macOS)
            ["-AUNOpenWatchWindow", video]
        #else
            ["-AUNOpenVideo", video]
        #endif
    }

    #if os(tvOS)
        /// Moves focus up or down to `target` with the remote, as a viewer would.
        /// A list row takes focus on its cell, not on the link inside it. Best effort: a frame without the focus is
        /// still kept.
        private static func focus(_ target: XCUIElement, in app: XCUIApplication) {
            guard target.waitForExistence(timeout: 30) else { return }
            let cell = app.cells.containing(.any, identifier: target.identifier).firstMatch
            for _ in 0..<12 {
                if target.hasFocus || (cell.exists && cell.hasFocus) { return }
                let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                XCUIRemote.shared.press(focused.exists && focused.frame.midY > target.frame.midY ? .up : .down)
            }
        }
    #endif
}
