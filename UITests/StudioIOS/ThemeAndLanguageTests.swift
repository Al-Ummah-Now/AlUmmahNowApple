import XCTest

/// Studio's theme and language on iPhone, iPad and Mac: the account button, "Accounts", "Theme and language".
extension XCUIApplication {
    @MainActor
    func openThemeAndLanguage(shootingRow: (() -> Void)? = nil) {
        let any = descendants(matching: .any)
        let account = any.matching(identifier: "account-button").firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        #if os(macOS)
            account.click()
            // The open menu may not be in the accessibility tree; "Accounts" is its last item (StudioSmokeTests).
            let manage = any["accounts-manage"].firstMatch
            if manage.waitForExistence(timeout: 2) {
                manage.click()
            } else {
                typeKey(.upArrow, modifierFlags: [])
                typeKey(.return, modifierFlags: [])
            }
        #else
            account.tap()
            accountsMenuItem.tap()
        #endif
        let row = any["accounts-theme-language"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        // Found without scrolling.
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10))
        shootingRow?()
        row.press()
        XCTAssertTrue(any["theme-light"].firstMatch.waitForExistence(timeout: 15))
    }
}

extension XCUIElement {
    @MainActor
    fileprivate func press() {
        #if os(macOS)
            click()
        #else
            tap()
        #endif
    }
}

final class ThemeAndLanguageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testAChoiceShowsAtOnceAndThereIsNoSystemOption() {
        let app = StoreScreenshot.launch("en", "dark", extra: ["-AUNFixtureSignedIn", "YES"])
        app.openThemeAndLanguage()
        let any = app.descendants(matching: .any)
        let light = any["theme-light"].firstMatch
        let dark = any["theme-dark"].firstMatch
        XCTAssertTrue(dark.isSelected)
        XCTAssertFalse(light.isSelected)
        XCTAssertEqual(any.matching(NSPredicate(format: "identifier BEGINSWITH 'theme-'")).count, 2)
        light.press()
        XCTAssertTrue(light.wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertFalse(dark.isSelected)
        any["language-ar"].firstMatch.press()
        XCTAssertTrue(light.wait(for: \.label, toEqual: "فاتح", timeout: 10), light.label)
        XCTAssertTrue(any["language-ar"].firstMatch.isSelected)
    }
}

extension StoreScreenshots {
    @MainActor
    func testThemeAndLanguageScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                #if os(macOS)
                    let app = launch(language, theme, height: 760)
                #else
                    let app = launch(language, theme, scrollTo: nil)
                #endif
                app.openThemeAndLanguage {
                    StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 80, name: "theme-row"))
                }
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 81, name: "theme-page"))
                // The other mode, picked by hand: the whole window and the sheet follow.
                app.descendants(matching: .any)[theme == "dark" ? "theme-light" : "theme-dark"].firstMatch.press()
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 82, name: "theme-changed"))
                app.terminate()
            }
        }
    }
}
