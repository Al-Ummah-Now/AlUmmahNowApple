import XCTest

/// The tag field on iPhone and iPad, on fixtures that answer in the server's format. The review frames run with
/// `AUN_FRAME_THEMES` in both languages.
final class StudioTagBoxTests: XCTestCase {
    static let longest = "Gratitude in ease and patience through hardship"
    static let tooLong = "This is far too long for a single tag and so it stays in the box"

    override func setUp() { continueAfterFailure = false }

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    private func launch(
        _ language: String, theme: String = "dark", tags: String = "normal", largestText: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNSampleVideos", "1", "-AUNLanguage", language,
            "-AUNTheme", theme, "-AUNFixtureTags", tags, "-ApplePersistenceIgnoreState", "YES",
        ]
        if largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// A chip or suggestion by the tag it shows.
    @MainActor
    private func part(_ app: XCUIApplication, _ id: String, _ tag: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", id, tag)).firstMatch
    }

    @MainActor
    private func openVideo(_ app: XCUIApplication, _ language: String) {
        app.openStudioTab(named: language == "ar" ? "المحتوى" : "Content")
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-fixture-content-"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        // With the largest text it is below the first screen.
        let row = part(app, "video-fixture-content-1")
        // From a video's card: a drag that starts on the buttons over the list does not scroll it.
        raise(row, in: app, by: 0.25, from: 0.8)
        row.tap()
    }

    /// The field in the upper part of the page, clear of the keyboard.
    @MainActor
    private func field(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let field = part(app, id)
        raise(field, in: app, by: 0.25)
        XCTAssertTrue(field.waitForExistence(timeout: 10), id)
        return field
    }

    @MainActor
    private func raise(_ element: XCUIElement, in app: XCUIApplication, by step: Double, from start: Double = 0.6) {
        for _ in 0..<8 {
            if element.exists, element.isHittable, element.frame.midY < app.frame.height * 0.6 { return }
            scroll(app, by: step, from: start)
        }
    }

    @MainActor
    private func scroll(_ app: XCUIApplication, by step: Double, from start: Double = 0.6) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start - step)),
            withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    @MainActor
    private func waitUntilInSight(_ element: XCUIElement, _ message: String) {
        let inSight = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
        // One look at the page can take CI's iPad nine seconds.
        XCTAssertEqual(XCTWaiter.wait(for: [inSight], timeout: 40), .completed, message)
    }

    /// The word in the other language, under the tags of the video, with the box still in view.
    @MainActor
    private func other(_ app: XCUIApplication, _ field: String) -> XCUIElement {
        let other = part(app, "\(field)-other", "صلاة")
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        raise(other, in: app, by: 0.1)
        return other
    }

    @MainActor
    private func keep(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(isPad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Typed hashes and commas make tags, the other language is offered and added with one tap, and a text that is too
    /// long stays in the box and comes back into view, with its message, when Save is pressed.
    @MainActor
    func testTagsInTheVideoEditor() {
        let app = launch("ar")
        openVideo(app, "ar")
        let box = field(app, "edit-tags")
        box.tap()
        box.typeText("#fiqh #Friday sermon, Prayer,")
        for tag in ["fiqh", "Friday sermon", "Prayer"] {
            XCTAssertTrue(part(app, "edit-tags-chip", tag).waitForExistence(timeout: 10), tag)
        }
        let other = other(app, "edit-tags")
        XCTAssertFalse(part(app, "edit-tags-chip", "صلاة").exists, "never added without a tap")
        other.tap()
        XCTAssertTrue(part(app, "edit-tags-chip", "صلاة").waitForExistence(timeout: 10))
        box.typeText(Self.tooLong)
        for _ in 0..<2 { scroll(app, by: 0.3) }
        app.buttons["edit-save"].firstMatch.tap()
        waitUntilInSight(part(app, "edit-tags-problem"), "Save shows what keeps it from saving")
        XCTAssertEqual(box.value as? String, Self.tooLong)
        XCTAssertTrue(app.buttons["edit-save"].exists, "the editor stays open")
    }

    /// Without the server's tag routes the field still makes tags, and Save takes what is left in the box.
    @MainActor
    func testTheFieldWorksWithoutSuggestions() {
        let app = launch("en", tags: "off")
        openVideo(app, "en")
        let box = field(app, "edit-tags")
        box.tap()
        box.typeText("fiqh, Prayer")
        XCTAssertTrue(part(app, "edit-tags-chip", "fiqh").waitForExistence(timeout: 10))
        XCTAssertFalse(part(app, "edit-tags-more").exists)
        app.buttons["edit-save"].firstMatch.tap()
        XCTAssertTrue(app.buttons["edit-save"].waitForNonExistence(timeout: 15))
        openVideo(app, "en")
        _ = field(app, "edit-tags")
        XCTAssertTrue(part(app, "edit-tags-chip", "Prayer").waitForExistence(timeout: 10))
    }

    /// Letters typed without a pause around a comma all arrive, in their order.
    @MainActor
    func testFastTypingKeepsEveryLetter() {
        let app = launch("en")
        openVideo(app, "en")
        let box = field(app, "edit-tags")
        box.tap()
        let words = ["fiqh", "Prayer", "Friday sermon", "Seerah", "Ramadan", "Zakat", "Hadith", "Patience", "Charity"]
        box.typeText(words.joined(separator: ",") + ",")
        XCTAssertTrue(part(app, "edit-tags-chip", "Charity").waitForExistence(timeout: 10))
        let chips = app.descendants(matching: .any).matching(identifier: "edit-tags-chip")
        XCTAssertEqual(chips.allElementsBoundByIndex.map(\.label), words)
    }

    // Apart, so that a failure in one leaves the pictures of the others.
    @MainActor func testEditorFramesEnglish() throws { try frames { editorFrames("en", $0) } }
    @MainActor func testEditorFramesArabic() throws { try frames { editorFrames("ar", $0) } }
    @MainActor func testFormFramesEnglish() throws { try frames { formFrames("en", $0) } }
    @MainActor func testFormFramesArabic() throws { try frames { formFrames("ar", $0) } }
    @MainActor func testFullFramesEnglish() throws { try frames { fullFrames("en", $0) } }
    @MainActor func testFullFramesArabic() throws { try frames { fullFrames("ar", $0) } }

    @MainActor
    private func frames(_ take: (String) -> Void) throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for theme in themes.split(separator: ",") { take(String(theme)) }
    }

    @MainActor
    private func editorFrames(_ language: String, _ theme: String) {
        let suffix = "\(language)-\(theme)"
        var app = launch(language, theme: theme)
        openVideo(app, language)
        let box = field(app, "edit-tags")
        XCTAssertTrue(part(app, "edit-tags-found", Self.longest).waitForExistence(timeout: 15))
        keep("2-from-this-video-\(suffix)")
        part(app, "edit-tags-found", Self.longest).tap()
        box.tap()
        box.typeText("#fiqh #صلاة_الفجر, Prayer,")
        _ = other(app, "edit-tags")
        keep("3-mixed-tags-\(suffix)")
        // The other language than the page's also starts beside the last chip.
        box.typeText(language == "ar" ? "Zakat" : "صيام")
        keep("4-typing-\(suffix)")
        box.typeText(",")
        part(app, "edit-tags-chip", Self.longest).press(forDuration: 1.2)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", Self.longest)).firstMatch.exists)
        keep("9-whole-tag-\(suffix)")
        part(app, "edit-heading").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        XCTAssertTrue(part(app, "tag-whole").waitForNonExistence(timeout: 10))
        box.tap()
        box.typeText(Self.tooLong)
        XCTAssertTrue(part(app, "edit-tags-problem").waitForExistence(timeout: 10))
        keep("5-too-long-\(suffix)")
        app.terminate()

        // Last: the field looks for a minute only, which the first launch on a slow machine can take.
        app = launch(language, theme: theme, tags: "pending")
        openVideo(app, language)
        _ = field(app, "edit-tags")
        XCTAssertTrue(part(app, "edit-tags-looking").waitForExistence(timeout: 10))
        keep("1-looking-\(suffix)")
        app.terminate()
    }

    /// As many tags as there can be and two more, and the largest text.
    @MainActor
    private func fullFrames(_ language: String, _ theme: String) {
        let suffix = "\(language)-\(theme)"
        let lesson = language == "ar" ? "درس" : "Lesson"
        var app = launch(language, theme: theme)
        openVideo(app, language)
        var box = field(app, "edit-tags")
        box.tap()
        box.typeText((1...32).map { "\(lesson) \($0)" }.joined(separator: ",") + ",")
        waitUntilInSight(part(app, "edit-tags-problem"), "the box stays in view under all its tags")
        keep("11-many-tags-\(suffix)")
        app.terminate()

        app = launch(language, theme: theme, largestText: true)
        openVideo(app, language)
        box = field(app, "edit-tags")
        XCTAssertTrue(part(app, "edit-tags-found").waitForExistence(timeout: 15))
        keep("12-largest-text-\(suffix)")
        box.tap()
        box.typeText("Prayer,\(Self.longest),")
        XCTAssertTrue(part(app, "edit-tags-other", "صلاة").waitForExistence(timeout: 10))
        keep("13-largest-text-tags-\(suffix)")
        app.terminate()
    }

    @MainActor
    private func formFrames(_ language: String, _ theme: String) {
        let suffix = "\(language)-\(theme)"
        var app = launch(language, theme: theme)
        app.openUpload(language)
        let upload = field(app, "upload-tags")
        upload.tap()
        upload.typeText("Prayer, fiqh,")
        _ = other(app, "upload-tags")
        keep("6-upload-\(suffix)")
        app.terminate()

        app = launch(language, theme: theme)
        app.openStudioTab(named: language == "ar" ? "المحتوى" : "Content")
        XCTAssertTrue(part(app, "video-fixture-content-1").waitForExistence(timeout: 20))
        app.buttons["content-select"].firstMatch.tap()
        part(app, "video-fixture-content-1").tap()
        app.buttons["bulk-edit"].firstMatch.tap()
        let bulk = field(app, "bulk-add-tags")
        bulk.tap()
        XCTAssertTrue(part(app, "bulk-add-tags-more").waitForExistence(timeout: 10))
        keep("7-bulk-\(suffix)")
        app.terminate()

        app = launch(language, theme: theme)
        app.openLive(language, card: "create-live")
        app.typeLiveTitle(language)
        XCTAssertTrue(part(app, "live-tags-found").waitForExistence(timeout: 15))
        keep("8-live-\(suffix)")
        app.terminate()
    }
}
