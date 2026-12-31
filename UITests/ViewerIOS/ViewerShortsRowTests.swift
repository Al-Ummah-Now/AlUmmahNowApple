#if os(iOS) || os(macOS)
    import XCTest

    /// The Shorts on Home as a viewer uses them, in English and Arabic.
    final class ViewerShortsRowTests: XCTestCase {
        override func setUp() { continueAfterFailure = false }

        @MainActor private func launch(_ language: String, shorts: String) -> XCUIApplication {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNFixturePlayable", "YES", "-AUNFixtureShorts", shorts, "-AUNLanguage", language,
                "-ApplePersistenceIgnoreState", "YES", "-AUNWindowHeight", "720", "-AUNWindowWidth", "960",
            ]
            app.launch()
            #if os(macOS)
                if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
            #endif
            return app
        }

        @MainActor private func activate(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 20))
            #if os(macOS)
                element.click()
            #else
                element.tap()
            #endif
        }

        @MainActor func testACardSpeaksItselfAndOpensThePlayerAtThatShort() {
            for (language, label, title) in [
                ("en", "Verses 1–31 of Surat Al-Kahf, 820 views, Al Ummah Now", "Verses 1–31 of Surat Al-Kahf"),
                ("ar", "الآيات ١–٣١ من سورة الكهف، ٨٢٠ مشاهدة، الأمة الآن", "الآيات ١–٣١ من سورة الكهف"),
            ] {
                let app = launch(language, shorts: "12")
                let first = app.buttons["short-card-fixture-5"].firstMatch
                ViewerShortsFrames.scroll(app, to: first)
                let wide = app.buttons["short-card-fixture-short-3"].firstMatch
                XCTAssertTrue(wide.waitForExistence(timeout: 10))
                // Some systems mark the number's own direction with invisible signs.
                let spoken = wide.label.filter { !("\u{2066}"..."\u{2069}").contains($0) }
                XCTAssertEqual(spoken, label)
                // In Arabic the row starts at the right and goes on to the left.
                let second = app.buttons["short-card-fixture-4"].firstMatch
                XCTAssertEqual(second.frame.minX > first.frame.minX, language == "en")
                XCTAssertEqual(second.frame.height, first.frame.height, accuracy: 1)
                let opened = first.frame.minY
                activate(wide)
                XCTAssertTrue(
                    app.descendants(matching: .any)["viewer-short-player"].firstMatch.waitForExistence(timeout: 20))
                XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 10))
                // Back on Home, at the same place.
                #if os(macOS)
                    let back = NSPredicate(format: "identifier IN %@", ["chevron.backward", "viewer-short-back"])
                    activate(app.toolbars.buttons.matching(back).firstMatch)
                #else
                    // On iPad the bar also holds the sidebar's button.
                    let back = app.navigationBars.buttons["BackButton"].firstMatch
                    (back.exists ? back : app.navigationBars.buttons.firstMatch).tap()
                #endif
                XCTAssertTrue(first.waitForExistence(timeout: 10))
                XCTAssertEqual(first.frame.minY, opened, accuracy: 4)
                app.terminate()
            }
        }

        @MainActor func testSeeAllShowsEveryShortAsTallCards() {
            let app = launch("en", shorts: "12")
            ViewerShortsFrames.scroll(app, to: app.buttons["short-card-fixture-5"].firstMatch)
            XCTAssertEqual(app.buttons["shorts-see-all"].firstMatch.label, "See all: Shorts")
            activate(app.buttons["shorts-see-all"].firstMatch)
            XCTAssertTrue(app.descendants(matching: .any)["shorts-list"].firstMatch.waitForExistence(timeout: 20))
            let card = app.buttons["short-card-fixture-4"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 20))
            XCTAssertGreaterThan(card.frame.height, card.frame.width * 1.7)
        }

        @MainActor func testTooFewShortsOrAnErrorLeaveHomeAsItWas() {
            for shorts in ["3", "fail"] {
                let app = launch("en", shorts: shorts)
                #if os(macOS)
                    // The first row of videos is under the window's edge, and is there only once it comes near.
                    XCTAssertTrue(app.buttons["Watch now"].firstMatch.waitForExistence(timeout: 30))
                    ViewerShortsFrames.scroll(app, to: StoreScreenshot.firstTrendingCard(app))
                #else
                    XCTAssertTrue(StoreScreenshot.firstTrendingCard(app).waitForExistence(timeout: 30))
                    app.swipeUp()
                #endif
                XCTAssertFalse(app.descendants(matching: .any)["rail-shorts"].exists, shorts)
                XCTAssertFalse(app.buttons["shorts-see-all"].exists, shorts)
                app.terminate()
            }
        }
    }
#endif
