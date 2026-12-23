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
            /// Studio's name under its icon.
            let studio: String
            let editWidget: String
            /// Studio's own words in the edit sheet (`widget.intent.channel.open`, `widget.sample.channel.second`).
            let open: String
            let second: String

            static func of(_ language: String) -> Words {
                language == "ar"
                    ? Words(
                        edit: "تعديل", add: "إضافة", done: "تم", studio: "الاستوديو", editWidget: "تعديل الأداة",
                        open: "القناة المفتوحة", second: "قناة ثانية للمثال")
                    : Words(
                        edit: "Edit", add: "Add Widget", done: "Done", studio: "Studio", editWidget: "Edit Widget",
                        open: "The one open", second: "Second sample channel")
            }
        }

        /// Adds widgets the way a person does; the sizes are the pages of the gallery. The gallery is Apple's and its buttons
        /// change between systems, so a step that isn't there skips the test and says which: the composed pictures stay. A
        /// widget that is there and draws nothing fails it.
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
                // The one on the Home Screen itself: a widget's own menu has "Edit Widget".
                let edit = board.buttons.matching(NSPredicate(format: "label ==[c] %@", words.edit)).firstMatch
                try XCTSkipUnless(edit.waitForExistence(timeout: 15), "no button \(words.edit)")
                edit.tap()
                try tap(board, words.add)
                let search = board.searchFields.firstMatch
                try XCTSkipUnless(search.waitForExistence(timeout: 15), "no search field in the widget gallery")
                search.tap()
                search.typeText(words.studio)
                let row = board.cells.containing(NSPredicate(format: "label CONTAINS[c] %@", words.studio)).firstMatch
                try XCTSkipUnless(row.waitForExistence(timeout: 15), "Studio is not in the widget gallery")
                row.tap()
                let middle = CGRect(x: 0.4, y: 0.52, width: 0.2, height: 0.12)
                XCTAssertTrue(waitForDrawing { Self.contrast(XCUIScreen.main.screenshot(), in: middle) }, "a blank gallery")
                keep(XCUIScreen.main.screenshot(), "5-settings", "real-gallery-\(index + 1)-\(language)")
                for _ in 0..<swipes {
                    if language == "ar" { board.swipeRight() } else { board.swipeLeft() }
                }
                keep(XCUIScreen.main.screenshot(), "5-settings", "real-gallery-size-\(index + 1)-\(language)")
                try tap(board, words.add)
                try tap(board, words.done)
            }
            // The app's own icon has the same name and is smaller.
            let placed = board.icons.matching(NSPredicate(format: "label CONTAINS[c] %@", words.studio)).allElementsBoundByIndex
                .filter { $0.isHittable && $0.frame.height > 120 }
            XCTAssertEqual(placed.count, 2, "Studio's widgets on the Home Screen")
            for widget in placed {
                let inside = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.6)
                XCTAssertTrue(waitForDrawing { Self.contrast(widget.screenshot(), in: inside) }, "a blank widget")
            }
            keep(XCUIScreen.main.screenshot(), "1-in-place", "real-home-\(language)")
            try pickAnotherChannel(placed[0], board, words, language)
        }

        /// The edit sheet of one widget: the other channel, so that two stand side by side.
        @MainActor
        private func pickAnotherChannel(
            _ widget: XCUIElement, _ board: XCUIApplication, _ words: Words, _ language: String
        ) throws {
            widget.press(forDuration: 1.5)
            try tap(board, words.editWidget)
            let any = board.descendants(matching: .any)
            // The sheet opens before it has read the widget's choice.
            let row = any.matching(NSPredicate(format: "label CONTAINS %@", words.open)).firstMatch
            try XCTSkipUnless(row.waitForExistence(timeout: 30), "no channel in the edit sheet")
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            keep(XCUIScreen.main.screenshot(), "5-settings", "real-edit-sheet-\(language)")
            try tap(board, words.open)
            let second = any.matching(NSPredicate(format: "label CONTAINS %@", words.second)).firstMatch
            try XCTSkipUnless(second.waitForExistence(timeout: 15), "no list of channels")
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            keep(XCUIScreen.main.screenshot(), "5-settings", "real-channel-list-\(language)")
            second.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            keep(XCUIScreen.main.screenshot(), "5-settings", "real-edit-sheet-picked-\(language)")
            XCUIDevice.shared.press(.home)
            RunLoop.current.run(until: Date().addingTimeInterval(10))
            keep(XCUIScreen.main.screenshot(), "1-in-place", "real-home-two-channels-\(language)")
        }

        /// A new widget is blank until its extension has drawn it, which takes a while on a busy machine.
        @MainActor
        private func waitForDrawing(_ contrast: () -> Int) -> Bool {
            for _ in 0..<30 {
                if contrast() > 60 { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(3))
            }
            return false
        }

        /// The difference between the lightest and the darkest point (0–255) in a part of the picture, given in shares of its
        /// size. An empty widget has none.
        @MainActor
        private static func contrast(_ screenshot: XCUIScreenshot, in part: CGRect) -> Int {
            guard let whole = screenshot.image.cgImage else { return 0 }
            let area = CGRect(
                x: part.minX * CGFloat(whole.width), y: part.minY * CGFloat(whole.height),
                width: part.width * CGFloat(whole.width), height: part.height * CGFloat(whole.height))
            let side = 200
            guard let image = whole.cropping(to: area),
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return 0 }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            guard let data = context.data else { return 0 }
            let points = UnsafeRawBufferPointer(start: data, count: side * side)
            return Int(points.max() ?? 0) - Int(points.min() ?? 0)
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
