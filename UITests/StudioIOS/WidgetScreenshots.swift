import XCTest

/// Studio's widgets page on iPhone and Mac, and its widgets on the simulator's real Home Screen. Pictures for review
/// (scripts/screenshots.sh studio-widgets-ios, studio-widgets-mac); skipped in normal test runs.
final class WidgetScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "review pictures run from scripts/screenshots.sh")
        continueAfterFailure = false
    }

    @MainActor
    private func keep(_ screenshot: XCUIScreenshot, _ folder: String, _ name: String) {
        #if os(macOS)
            let platform = "mac"
        #else
            let platform = "ios"
        #endif
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "widgetframe__\(platform)-\(folder)__\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The account button, "Accounts", "Widgets".
    @MainActor
    private func openWidgetsPage(_ app: XCUIApplication) {
        let any = app.descendants(matching: .any)
        let account = any.matching(identifier: "account-button").firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        #if os(macOS)
            account.click()
            // The open menu may not be in the accessibility tree; "Accounts" is its last item (StudioSmokeTests).
            let manage = any["accounts-manage"].firstMatch
            if manage.waitForExistence(timeout: 2) {
                manage.click()
            } else {
                app.typeKey(.upArrow, modifierFlags: [])
                app.typeKey(.return, modifierFlags: [])
            }
        #else
            account.tap()
            app.accountsMenuItem.tap()
        #endif
        let row = any["accounts-widgets"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        #if os(macOS)
            // The list goes on under the sheet's button bar.
            app.sheets.firstMatch.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -160)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            row.click()
        #else
            for _ in 0..<4 where !row.isHittable { app.swipeUp() }
            row.tap()
        #endif
        XCTAssertTrue(any["widgets-balanced"].firstMatch.waitForExistence(timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    @MainActor
    func testWidgetsPage() throws {
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"])
                openWidgetsPage(app)
                #if os(macOS)
                    keep(app.windows.firstMatch.screenshot(), "5-settings", "widgets-page-\(language)-\(theme)")
                #else
                    keep(XCUIScreen.main.screenshot(), "5-settings", "widgets-page-\(language)-\(theme)")
                    app.swipeUp()
                    RunLoop.current.run(until: Date().addingTimeInterval(1))
                    keep(XCUIScreen.main.screenshot(), "5-settings", "widgets-page-end-\(language)-\(theme)")
                #endif
                app.terminate()
            }
        }
    }

    #if os(iOS)
        /// The words of the system's own Home Screen editing in the simulator's language.
        private struct Words {
            let edit: String
            let add: String
            let done: String

            static func of(_ language: String) -> Words {
                language == "ar"
                    ? Words(edit: "تعديل", add: "إضافة", done: "تم") : Words(edit: "Edit", add: "Add Widget", done: "Done")
            }
        }

        /// Adds widgets the way a person does; the sizes are the pages of the gallery. The gallery is Apple's and its buttons
        /// change between systems, so a step that isn't there skips the test and says which: the composed pictures stay.
        @MainActor
        func testHomeScreen() throws {
            let language = StoreScreenshot.languages.first ?? "en"
            let words = Words.of(language)
            // Studio has to have run once for the system to know its widgets.
            let app = StoreScreenshot.launch(language, "dark", extra: ["-AUNFixtureSignedIn", "YES"])
            XCTAssertTrue(
                app.descendants(matching: .any).matching(identifier: "account-button").firstMatch.waitForExistence(timeout: 30))
            XCUIDevice.shared.press(.home)
            let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            defer {
                keep(XCUIScreen.main.screenshot(), "1-in-place", "real-home-last-step-\(language)")
                let tree = XCTAttachment(string: board.debugDescription)
                tree.name = "springboard-tree"
                tree.lifetime = .keepAlways
                add(tree)
            }
            try XCTSkipUnless(board.wait(for: .runningForeground, timeout: 15), "no Home Screen")
            XCUIDevice.shared.press(.home)
            for (index, swipes) in [1, 0].enumerated() {
                board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
                try tap(board, words.edit)
                try tap(board, words.add)
                let search = board.searchFields.firstMatch
                try XCTSkipUnless(search.waitForExistence(timeout: 15), "no search field in the widget gallery")
                search.tap()
                search.typeText("Studio")
                let row = board.cells.containing(NSPredicate(format: "label CONTAINS[c] %@", "Studio")).firstMatch
                try XCTSkipUnless(row.waitForExistence(timeout: 15), "Studio is not in the widget gallery")
                row.tap()
                keep(XCUIScreen.main.screenshot(), "5-settings", "real-gallery-\(index + 1)-\(language)")
                for _ in 0..<swipes {
                    if language == "ar" { board.swipeRight() } else { board.swipeLeft() }
                }
                keep(XCUIScreen.main.screenshot(), "5-settings", "real-gallery-size-\(index + 1)-\(language)")
                try tap(board, words.add)
                try tap(board, words.done)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            keep(XCUIScreen.main.screenshot(), "1-in-place", "real-home-\(language)")
        }

        /// The last button whose name has `word` in it: the gallery's own lies above the one of the screen behind it.
        @MainActor
        private func tap(_ board: XCUIApplication, _ word: String) throws {
            let matches = board.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", word))
            try XCTSkipUnless(matches.firstMatch.waitForExistence(timeout: 15), "no button \(word)")
            let hit = matches.allElementsBoundByIndex.last { $0.isHittable } ?? matches.firstMatch
            hit.tap()
        }
    #endif
}
