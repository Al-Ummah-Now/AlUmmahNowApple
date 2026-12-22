import XCTest

/// Review frames of the cards with and without views, the search that finds nothing and the language setting.
@MainActor
enum CardsSearchLanguageFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        func capture(_ app: XCUIApplication, _ index: Int, _ name: String, menu: Bool = false) {
            let shot = StoreScreenshot.Shot(language: language, theme: theme, index: index, name: name)
            #if !os(tvOS)
                // Small scrolls until no text is cut by the screen or window edge.
                if index != 84 { return ViewerNavigationFrames.captureLifting(app, test, shot) }
            #endif
            StoreScreenshot.capture(app, test, shot, windowWithMenu: menu)
        }
        let unwatched = ["-AUNFixtureUnwatched", "YES"]
        #if os(macOS)
            // The hero and the first row of cards, whole.
            let homeSize = ["-AUNWindowHeight", "\(Int(StoreScreenshot.viewerHomeHeight))"]
        #else
            let homeSize: [String] = []
        #endif

        let home = StoreScreenshot.launch(language, theme, extra: unwatched + homeSize)
        #if os(tvOS)
            XCTAssertTrue(home.buttons["hero"].waitForExistence(timeout: 30), home.debugDescription)
            capture(home, 80, "cards-hero")
            XCUIRemote.shared.press(.down)
        #else
            XCTAssertTrue(StoreScreenshot.firstTrendingCard(home).waitForExistence(timeout: 30), home.debugDescription)
            capture(home, 80, "cards-hero")
            home.terminate()
            home.launchArguments.removeLast(homeSize.count)
            home.launchArguments += ["-AUNScrollTo", "rail-trending"]
            home.launch()
            XCTAssertTrue(StoreScreenshot.firstTrendingCard(home).waitForExistence(timeout: 30), home.debugDescription)
        #endif
        capture(home, 81, "cards")
        home.terminate()

        let playlist = language == "ar" ? "مرئيات مختارة" : "Selected videos"
        let rows = StoreScreenshot.launch(
            language, theme, extra: unwatched + ["-AUNReviewDestination", "search", "-AUNReviewQuery", playlist])
        ViewerNavigationFrames.open(rows.buttons[playlist].firstMatch, in: rows)
        XCTAssertTrue(
            rows.descendants(matching: .any)["video-card-fixture-7"].firstMatch.waitForExistence(timeout: 30),
            rows.debugDescription)
        capture(rows, 82, "playlist-rows")
        rows.terminate()

        // A query in the other script shows that it keeps its own direction.
        let search = StoreScreenshot.launch(
            language, theme,
            extra: ["-AUNReviewDestination", "search", "-AUNReviewQuery", language == "ar" ? "Zzyzx 2026" : "زززز ٢٠٢٦"])
        let topic = search.descendants(matching: .any)["explore-topic-quran_tafsir"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 30), search.debugDescription)
        capture(search, 83, "search-nothing-found")
        search.terminate()

        #if os(tvOS)
            // The settings row is the last of home.
            let settings = StoreScreenshot.launch(language, theme)
            XCTAssertTrue(settings.buttons["hero"].waitForExistence(timeout: 30), settings.debugDescription)
            settings.terminate()
            settings.launchArguments = matchingDevice(settings.launchArguments)
            settings.launch()
            let toggle = settings.buttons["language-toggle"].firstMatch
            for _ in 0..<12 where !(toggle.exists && toggle.hasFocus) { XCUIRemote.shared.press(.down) }
            XCTAssertTrue(toggle.exists, settings.debugDescription)
            capture(settings, 84, "language")
        #else
            let settings = StoreScreenshot.launch(language, theme, extra: homeSize)
            settings.terminate()
            settings.launchArguments = matchingDevice(settings.launchArguments)
            settings.launch()
            let menu = settings.descendants(matching: .any)["settings-menu"].firstMatch
            ViewerNavigationFrames.open(menu, in: settings)
            #if os(macOS)
                let row = settings.menuItems[language == "ar" ? "اللغة" : "Language"].firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 10), settings.debugDescription)
                row.hover()
                XCTAssertTrue(
                    settings.menuItems[deviceTitle(language)].firstMatch.waitForExistence(timeout: 10),
                    settings.debugDescription)
                capture(settings, 84, "language", menu: true)
            #else
                let row = settings.buttons["language-device"].firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 10), settings.debugDescription)
                XCTAssertEqual(row.label, deviceTitle(language))
                XCTAssertTrue(row.isSelected)
                capture(settings, 84, "language")
            #endif
        #endif
        settings.terminate()
    }

    private static func deviceTitle(_ language: String) -> String {
        language == "ar" ? "مطابقة الجهاز (العربية)" : "Match device (English)"
    }

    /// Without the stored language: the app then reads the device's (`-AppleLanguages`).
    private static func matchingDevice(_ arguments: [String]) -> [String] {
        guard let index = arguments.firstIndex(of: "-AUNLanguage") else { return arguments }
        var arguments = arguments
        arguments.removeSubrange(index...(index + 1))
        return arguments
    }
}
