import XCTest

/// The tag field on the Mac, on fixtures that answer in the server's format. The review frames run with
/// `AUN_FRAME_THEMES` in both languages.
final class StudioTagBoxTests: XCTestCase {
    private static let longest = "Gratitude in ease and patience through hardship"
    private static let tooLong = "This is far too long for a single tag and so it stays in the box"

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, section: String, theme: String = "dark", tags: String = "normal") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNSampleVideos", "1", "-AUNLanguage", language,
            "-AUNTheme", theme, "-AUNFixtureTags", tags, "-AUNStudioSection", section, "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        return app
    }

    @MainActor
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// A chip or suggestion by the tag it shows. AppKit gives a text as its value, a button's as its label.
    @MainActor
    private func part(_ app: XCUIApplication, _ id: String, _ tag: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)", id, tag, tag))
            .firstMatch
    }

    @MainActor
    private func openVideo(_ app: XCUIApplication) -> XCUIElement {
        let row = part(app, "video-fixture-content-1")
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        row.doubleClick()
        // CI can send the second click more than a second after the first: two single clicks, which only select.
        if !app.textFields["edit-tags"].firstMatch.waitForExistence(timeout: 5) { row.doubleClick() }
        return field(app, "edit-tags")
    }

    /// CI's screen is short: a click below a sheet's edge would land on its buttons.
    @MainActor
    private func scrollToTags(_ box: XCUIElement) {
        box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -240)
    }

    @MainActor
    private func field(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let field = app.textFields[id].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), id)
        return field
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "frame_mac_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Letters typed without a pause around a comma all arrive, in their order.
    @MainActor
    func testFastTypingKeepsEveryLetter() {
        let app = launch("en", section: "content")
        let box = openVideo(app)
        box.click()
        let words = ["fiqh", "Prayer", "Friday sermon", "Seerah", "Ramadan", "Zakat", "Hadith", "Patience", "Charity"]
        box.typeText(words.joined(separator: ",") + ",")
        XCTAssertTrue(part(app, "edit-tags-chip", "Charity").waitForExistence(timeout: 10))
        let chips = app.descendants(matching: .any).matching(identifier: "edit-tags-chip")
        // The Mac has a text's words in its value.
        XCTAssertEqual(chips.allElementsBoundByIndex.map { $0.value as? String }, words)
    }

    /// Return ends a tag and leaves the sheet open, though Save is the sheet's default button. Backspace in an empty box
    /// takes the last tag. A pasted list keeps its lines apart.
    @MainActor
    func testReturnBackspaceAndPaste() {
        let app = launch("en", section: "content")
        let box = openVideo(app)
        box.click()
        box.typeText("fiqh\r")
        XCTAssertTrue(part(app, "edit-tags-chip", "fiqh").waitForExistence(timeout: 10))
        XCTAssertTrue(box.exists, "Return did not save")
        box.typeText("Prayer\r")
        XCTAssertTrue(part(app, "edit-tags-chip", "Prayer").waitForExistence(timeout: 10))
        box.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(part(app, "edit-tags-chip", "Prayer").waitForNonExistence(timeout: 10))
        XCTAssertTrue(part(app, "edit-tags-chip", "fiqh").exists)

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Seerah\n#صلاة_الفجر\n\(Self.tooLong)", forType: .string)
        box.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(part(app, "edit-tags-chip", "Seerah").waitForExistence(timeout: 10))
        XCTAssertTrue(part(app, "edit-tags-chip", "صلاة الفجر").exists)
        XCTAssertTrue(part(app, "edit-tags-problem").exists)
        app.buttons["edit-save"].firstMatch.click()
        XCTAssertTrue(box.exists, "Save shows the message and keeps the text")
        XCTAssertEqual(box.value as? String, Self.tooLong)
    }

    @MainActor
    func testReviewFrames() throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for theme in themes.split(separator: ",").map(String.init) {
            for language in ["en", "ar"] {
                let suffix = "\(language)-\(theme)"
                var app = launch(language, section: "content", theme: theme, tags: "pending")
                scrollToTags(openVideo(app))
                XCTAssertTrue(part(app, "edit-tags-looking").waitForExistence(timeout: 10))
                keep(app, "1-looking-\(suffix)")
                app.terminate()

                app = launch(language, section: "content", theme: theme)
                let box = openVideo(app)
                scrollToTags(box)
                let long = part(app, "edit-tags-found", Self.longest)
                XCTAssertTrue(long.waitForExistence(timeout: 15))
                box.click()
                keep(app, "2-from-this-video-\(suffix)")
                long.click()
                box.click()
                box.typeText("#fiqh #صلاة_الفجر, Prayer,")
                XCTAssertTrue(part(app, "edit-tags-other", "صلاة").waitForExistence(timeout: 10))
                keep(app, "3-mixed-tags-\(suffix)")
                // The other language than the page's also starts beside the last chip.
                box.typeText(language == "ar" ? "Zakat" : "صيام")
                keep(app, "4-typing-\(suffix)")
                box.typeText(",\(Self.tooLong)")
                XCTAssertTrue(part(app, "edit-tags-problem").waitForExistence(timeout: 10))
                keep(app, "5-too-long-\(suffix)")
                app.terminate()

                // As many tags as there can be and two more.
                app = launch(language, section: "content", theme: theme)
                let full = openVideo(app)
                scrollToTags(full)
                full.click()
                let lesson = language == "ar" ? "درس" : "Lesson"
                full.typeText((1...32).map { "\(lesson) \($0)" }.joined(separator: ",") + ",")
                XCTAssertTrue(part(app, "edit-tags-problem").waitForExistence(timeout: 10))
                keep(app, "11-many-tags-\(suffix)")
                app.terminate()

                app = launch(language, section: "upload", theme: theme)
                let upload = field(app, "upload-tags")
                keep(app, "9-upload-form-\(suffix)")
                upload.click()
                upload.typeText("Prayer, fiqh,")
                XCTAssertTrue(part(app, "upload-tags-other", "صلاة").waitForExistence(timeout: 10))
                scrollToTags(upload)
                keep(app, "6-upload-\(suffix)")
                app.terminate()

                app = launch(language, section: "content", theme: theme)
                XCTAssertTrue(part(app, "video-fixture-content-1").waitForExistence(timeout: 30))
                part(app, "video-fixture-content-1").click()
                app.buttons["bulk-edit"].firstMatch.click()
                field(app, "bulk-add-tags").click()
                XCTAssertTrue(part(app, "bulk-add-tags-more").waitForExistence(timeout: 10))
                keep(app, "7-bulk-\(suffix)")
                app.terminate()

                app = launch(language, section: "live", theme: theme)
                XCTAssertTrue(app.textFields["live-title"].waitForExistence(timeout: 30))
                app.typeLiveTitle(language)
                part(app, "live-more").click()
                XCTAssertTrue(part(app, "live-tags-found").waitForExistence(timeout: 15))
                scrollToTags(field(app, "live-tags"))
                keep(app, "8-live-\(suffix)")
                app.terminate()

                app = launch(language, section: "home", theme: theme)
                let actions = part(app, "held-actions-fixture-held-1")
                XCTAssertTrue(actions.waitForExistence(timeout: 30))
                let page = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                for _ in 0..<10 where !actions.isHittable { page.scroll(byDeltaX: 0, deltaY: -160) }
                actions.click()
                app.menuItems[language == "ar" ? "الإبلاغ عن التعليق" : "Report comment"].firstMatch.click()
                XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 10))
                keep(app, "10-report-comment-\(suffix)")
                app.terminate()
            }
        }
    }
}
