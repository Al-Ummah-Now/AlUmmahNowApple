import XCTest

/// Review frames of the subtitle font with vowel marks: the choice, an Arabic line in the usual font and in this one, a
/// line with a verse, a line over two rows, and an English one, on every viewer.
@MainActor
enum ViewerCaptionFontFrames {
    private static let line = "السلام عليكم ورحمة الله، وأهلا بكم في هذا اللقاء."
    private static let verse = "قال الله تعالى: ﴿قُلْ هُوَ ٱللَّهُ أَحَدٌ﴾ (الإخلاص ١)\\nالمصدر: مؤسسة القرآن"
    private static let rows = "نتأمل اليوم معنى الصبر عند الشدة،\\nوكيف نشكر الله في كل حال."

    static func record(_ test: XCTestCase, language: String, theme: String) {
        let shots: [(String, String, Bool, Bool)] = [
            ("usual-font", line, true, false), ("vowel-marks", line, true, true), ("verse", verse, true, true),
            ("two-rows", rows, true, true), ("english", line, false, true),
        ]
        for (offset, (name, text, arabic, marks)) in shots.enumerated() {
            let app = open(language, theme, caption: text, marks: marks)
            choose(arabic ? "العربية" : "English", in: app)
            expectCue(app)
            #if !os(tvOS)
                // The poster covers the caption until the video plays, and the video may start by itself
                let poster = app.buttons.matching(NSPredicate(format: "identifier IN {'player', 'player-poster'}")).firstMatch
                if !poster.waitForNonExistence(timeout: 8) {
                    ViewerNavigationFrames.open(poster, in: app)
                    XCTAssertTrue(poster.waitForNonExistence(timeout: 20), app.debugDescription)
                }
            #endif
            // The controls go, the caption stays
            RunLoop.current.run(until: Date().addingTimeInterval(6))
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: 80 + offset, name: "caption-\(name)"),
                checksEdges: false)
            if name == "vowel-marks" {
                #if os(tvOS)
                    // A running clock keeps the picture from settling before the menu closes
                    XCUIRemote.shared.press(.playPause)
                #endif
                openMenu(app)
                StoreScreenshot.capture(
                    app, test, .init(language: language, theme: theme, index: 79, name: "caption-font-choice"),
                    wholeScreen: true, checksEdges: false)
                #if os(macOS)
                    // An app ended with its menu open starts without a window
                    app.typeKey(.escape, modifierFlags: [])
                #endif
            }
            app.terminate()
        }
    }

    private static func open(_ language: String, _ theme: String, caption: String, marks: Bool) -> XCUIApplication {
        let extra = ["-AUNFixtureArabicCaption", caption, "-AUNCaptionVowelMarks", marks ? "YES" : "NO"]
        #if os(tvOS)
            let app = StoreScreenshot.launch(language, theme, extra: extra)
            ViewerNavigationFrames.open(app.buttons["hero"], in: app)
            return app
        #elseif os(iOS)
            return StoreScreenshot.launch(language, theme, extra: ["-AUNOpenVideo", FixtureIDs.firstVideo] + extra)
        #else
            let app = StoreScreenshot.launch(language, theme, extra: extra)
            if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
            ViewerNavigationFrames.open(app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch, in: app)
            return app
        #endif
    }

    private static func openMenu(_ app: XCUIApplication) {
        #if os(tvOS)
            let title = NSPredicate(format: "label == 'Subtitles' OR label == 'الترجمة'")
            let menu = app.descendants(matching: .any).matching(title).firstMatch
            for _ in 0..<6 where !menu.exists {
                XCUIRemote.shared.press(.up)
                RunLoop.current.run(until: Date().addingTimeInterval(1))
            }
            focus(menu, in: app)
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            let menu = app.descendants(matching: .any)["subtitles-menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 30), app.debugDescription)
            menu.click()
        #else
            let menu = app.buttons["subtitles-menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 30), app.debugDescription)
            menu.tap()
        #endif
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    private static func choose(_ track: String, in app: XCUIApplication) {
        openMenu(app)
        #if os(tvOS)
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", track)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
            focus(item, in: app)
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            let item = app.menuItems[track].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
            item.click()
        #else
            let item = app.buttons[track].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
            item.tap()
        #endif
    }

    private static func expectCue(_ app: XCUIApplication) {
        // On the Mac the player's own identifier covers the ones inside it
        let named = NSPredicate(format: "identifier IN {'subtitle-cue', 'player'}")
        let cue = app.staticTexts.matching(named).firstMatch
        XCTAssertTrue(cue.waitForExistence(timeout: 20), app.debugDescription)
    }

    #if os(tvOS)
        /// Moves the remote's focus onto an element of the player's own controls, up and down first, then along the row.
        private static func focus(_ element: XCUIElement, in app: XCUIApplication) {
            XCTAssertTrue(element.waitForExistence(timeout: 10), app.debugDescription)
            for _ in 0..<16 where !element.hasFocus {
                let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                let (from, to) = (focused.exists ? focused.frame : .zero, element.frame)
                // With the timeline focused the whole player counts as focused; the buttons are above it
                let isPlayer = !focused.exists || from.height > app.frame.height / 2
                if isPlayer || abs(from.midY - to.midY) > to.height / 2 {
                    XCUIRemote.shared.press(isPlayer || from.midY > to.midY ? .up : .down)
                } else {
                    XCUIRemote.shared.press(from.midX > to.midX ? .left : .right)
                }
            }
            XCTAssertTrue(element.hasFocus, app.debugDescription)
        }
    #endif
}
