import XCTest

/// Studio's language on iPhone, iPad and Mac: found on the sign-in screen and in the channel picture's menu, at work at
/// once, and kept by the device. The review frames run with `AUN_FRAME_THEMES`.
final class StudioLanguageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// `language` nil starts the app with what it stored: the launch argument would hide it.
    @MainActor
    private func launch(_ language: String?, signedIn: Bool, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", signedIn ? "YES" : "NO", "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
            ] + (language.map { ["-AUNLanguage", $0] } ?? []) + extra
        app.launch()
        return app
    }

    @MainActor
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func press(_ app: XCUIApplication, _ id: String) {
        let element = part(app, id)
        XCTAssertTrue(element.waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
        #if os(macOS)
            element.click()
        #else
            element.tap()
        #endif
    }

    /// Whether `id` is in the right half of the window.
    @MainActor
    private func isRight(_ app: XCUIApplication, _ id: String) -> Bool {
        part(app, id).frame.midX > app.windows.firstMatch.frame.midX
    }

    /// The account button names the channel once the channels are read.
    @MainActor
    private func waitForChannels(_ app: XCUIApplication) {
        let account = part(app, "account-button")
        XCTAssertTrue(account.waitForExistence(timeout: 30), app.debugDescription)
        let named = NSPredicate(format: "value CONTAINS 'Al Ummah Now' OR value CONTAINS 'الأمة الآن'")
        let loaded = XCTNSPredicateExpectation(predicate: named, object: account)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 30), .completed)
        #if os(macOS)
            let buttons = app.descendants(matching: .any).matching(identifier: "account-button")
            XCTAssertEqual(buttons.count, 1, "one button, not one for each line of it\n\(app.debugDescription)")
        #endif
    }

    /// The menu with the channels read.
    @MainActor
    private func openMenu(_ app: XCUIApplication) {
        waitForChannels(app)
        press(app, "account-button")
    }

    /// "Accounts" is the menu's last item and "Theme and language" the one above it. An open Mac menu may be missing
    /// from the accessibility tree; the arrow keys reach it then.
    @MainActor
    private func choose(_ app: XCUIApplication, _ id: String, fromTheEnd steps: Int, showing words: String? = nil) {
        #if os(macOS)
            guard part(app, id).waitForExistence(timeout: 2) else {
                for _ in 0..<steps { app.typeKey(.upArrow, modifierFlags: []) }
                app.typeKey(.return, modifierFlags: [])
                return
            }
        #else
            XCTAssertTrue(part(app, id).waitForExistence(timeout: 10), app.debugDescription)
        #endif
        if let words {
            let item = part(app, id)
            XCTAssertTrue("\(item.label) \(item.title)".contains(words), "\(item.label) \(item.title)")
        }
        press(app, id)
    }

    @MainActor
    private func openLanguage(_ app: XCUIApplication, showing words: String) {
        openMenu(app)
        choose(app, "identity-theme-language", fromTheEnd: 2, showing: words)
        XCTAssertTrue(part(app, "language-ar").waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    func testTheSignInScreenChangesTheLanguageAndTheDeviceKeepsIt() {
        var app = launch("en", signedIn: false)
        let other = part(app, "language-switch")
        XCTAssertTrue(other.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(other.label, "العربية")
        XCTAssertTrue(isRight(app, "language-switch"))
        press(app, "language-switch")
        XCTAssertTrue(other.wait(for: \.label, toEqual: "English", timeout: 10), other.label)
        XCTAssertFalse(isRight(app, "language-switch"), "the page turned over at once")

        press(app, "sign-in")
        XCTAssertTrue(part(app, "account-button").waitForExistence(timeout: 30), app.debugDescription)
        assertArabicStudio(app)

        openMenu(app)
        choose(app, "accounts-manage", fromTheEnd: 1)
        press(app, "account-sign-out-fixture-creator")
        press(app, "confirm-action")
        XCTAssertTrue(part(app, "language-switch").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(part(app, "language-switch").label, "English", "signing out keeps the language")

        app.terminate()
        app = launch(nil, signedIn: false)
        XCTAssertTrue(part(app, "language-switch").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(part(app, "language-switch").label, "English", "a restart keeps the language")
        press(app, "language-switch")
        XCTAssertTrue(part(app, "language-switch").wait(for: \.label, toEqual: "العربية", timeout: 10))
    }

    @MainActor
    func testTheMenuChangesTheLanguageAndTheDeviceKeepsIt() {
        var app = launch("en", signedIn: true)
        openLanguage(app, showing: "English")
        XCTAssertTrue(part(app, "language-en").isSelected)
        XCTAssertTrue(part(app, "language-device").label.hasPrefix("Match device"))
        press(app, "language-ar")
        XCTAssertTrue(part(app, "theme-light").wait(for: \.label, toEqual: "فاتح", timeout: 10))
        press(app, "theme-language-done")
        XCTAssertTrue(part(app, "language-ar").waitForNonExistence(timeout: 10))
        assertArabicStudio(app)

        app.terminate()
        app = launch(nil, signedIn: true)
        openLanguage(app, showing: "العربية")
        XCTAssertTrue(part(app, "language-ar").isSelected, "a restart keeps the language")
        press(app, "language-en")
        XCTAssertTrue(part(app, "theme-light").wait(for: \.label, toEqual: "Light", timeout: 10))
    }

    /// Turned over, with everything in the header still there: the picture on the left on iPhone and iPad, the sidebar on
    /// the right on the Mac.
    @MainActor
    private func assertArabicStudio(_ app: XCUIApplication) {
        XCTAssertTrue(part(app, "notifications-bell").waitForExistence(timeout: 20), app.debugDescription)
        #if os(macOS)
            XCTAssertTrue(isRight(app, "account-button"), "\(part(app, "account-button").frame)")
        #else
            XCTAssertFalse(isRight(app, "notifications-bell"), "\(part(app, "notifications-bell").frame)")
            XCTAssertFalse(isRight(app, "account-button"), "\(part(app, "account-button").frame)")
        #endif
    }

    /// The whole window turned over: every part is where a fresh start in that language puts it, whether the language
    /// was picked with Studio open or before signing in.
    @MainActor
    func testTheWindowIsAsAfterARestart() { checkTheWindowIsAsAfterARestart() }

    #if os(macOS)
        /// With a mouse the scroll bars always show and take room on their side.
        @MainActor
        func testTheWindowIsAsAfterARestartWithAMouse() {
            checkTheWindowIsAsAfterARestart(extra: ["-AppleShowScrollBars", "Always"])
        }
    #endif

    @MainActor
    private func checkTheWindowIsAsAfterARestart(extra: [String] = []) {
        #if os(macOS)
            let parts = ["account-button", "section-home", "notifications-bell", "dashboard-counts"]
        #else
            let parts = ["account-button", "notifications-bell", "dashboard-counts"]
        #endif
        for (from, to) in [("en", "ar"), ("ar", "en")] {
            var app = launch(to, signedIn: true, extra: extra)
            waitForChannels(app)
            let fresh = WindowPlaces(app, parts)
            app.terminate()

            app = launch(from, signedIn: true, extra: extra)
            openMenu(app)
            choose(app, "identity-theme-language", fromTheEnd: 2)
            press(app, "language-\(to)")
            press(app, "theme-language-done")
            fresh.check(app)
            app.terminate()

            app = launch(from, signedIn: false, extra: extra)
            press(app, "language-switch")
            press(app, "sign-in")
            fresh.check(app)
            app.terminate()
        }
    }

    @MainActor
    func testReviewFrames() throws {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for language in ["en", "ar"] {
            func keep(_ app: XCUIApplication, _ index: Int, _ name: String, menu: Bool = false) {
                StoreScreenshot.capture(
                    app, self, .init(language: language, theme: "dark", index: index, name: name), windowWithMenu: menu,
                    checksEdges: false)
            }
            var app = StoreScreenshot.launch(language, "dark", extra: ["-AUNFixtureSignedIn", "NO"])
            XCTAssertTrue(part(app, "language-switch").waitForExistence(timeout: 30))
            keep(app, 1, "sign-in")
            // The same screen's switch pressed, then signed in: Studio as it is without a restart.
            press(app, "language-switch")
            press(app, "sign-in")
            XCTAssertTrue(part(app, "account-button").waitForExistence(timeout: 30))
            keep(app, 4, "after-switching")
            app.terminate()

            app = StoreScreenshot.launch(language, "dark", extra: ["-AUNFixtureSignedIn", "YES"])
            #if os(iOS)
                // A list that is behind another tab when the language changes.
                XCTAssertTrue(part(app, "account-button").waitForExistence(timeout: 30))
                app.openStudioTab(named: "Content", "المحتوى")
                app.openStudioTab(named: "Dashboard", "لوحة التحكم")
            #endif
            openMenu(app)
            keep(app, 2, "menu", menu: true)
            choose(app, "identity-theme-language", fromTheEnd: 2)
            XCTAssertTrue(part(app, "language-ar").waitForExistence(timeout: 15))
            keep(app, 3, "theme-and-language")
            // The other language picked here: Studio behind it as it is without a restart.
            press(app, language == "ar" ? "language-en" : "language-ar")
            press(app, "theme-language-done")
            XCTAssertTrue(part(app, "language-ar").waitForNonExistence(timeout: 10))
            keep(app, 5, "after-choosing")
            #if os(iOS)
                app.openStudioTab(named: "Content", "المحتوى")
                keep(app, 6, "behind-a-tab")
            #endif
            app.terminate()
        }
    }
}
