import XCTest

/// What an upload says on slow and broken internet, on fixtures that stand in each state (`-AUNFixtureUploads`): the words,
/// the one button, and nothing cut in the largest text. The review frames run with `AUN_FRAME_THEMES`.
final class UploadStatesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let states = ["slow", "offline", "needsYou", "terms", "goingOn", "good", "processed"]
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    private func launch(_ language: String, _ state: String, theme: String = "dark", largest: Bool = false, opening: Bool = true)
        -> XCUIApplication
    {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
            "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureUploads", state == "terms" ? "needsYou" : state,
        ]
        if state == "terms" { app.launchArguments += ["-AUNFixtureTermsMode", "required"] }
        if largest {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        if opening { app.openUpload(language) }
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    @MainActor
    private func keep(_ name: String) {
        // The page has slid in, and a swipe has come to rest.
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(isPad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func says(_ app: XCUIApplication, _ index: Int) -> String {
        let state = element(app, "upload-state-\(index)")
        XCTAssertTrue(state.waitForExistence(timeout: 20))
        return unmarked(state.value as? String ?? "")
    }

    /// Without the marks that keep the direction of a number or a title in Arabic.
    private func unmarked(_ text: String) -> String {
        text.filter { !["\u{061C}", "\u{200E}", "\u{200F}", "\u{2068}", "\u{2069}"].contains($0) }
    }

    @MainActor
    func testASlowLineSaysSoAndTheNoteIsShownOnce() {
        let app = launch("en", "slow")
        XCTAssertEqual(says(app, 0), "42% uploaded, about 3 hours left Your internet is slow. Your video is still uploading.")
        XCTAssertEqual(says(app, 1), "Waiting its turn 8% is saved.")
        XCTAssertEqual(says(app, 2), "Waiting its turn On slow internet, videos upload one at a time.")
        let note = app.buttons["upload-swipe-note-read"]
        XCTAssertTrue(note.exists)
        let device = isPad ? "You can lock your iPad" : "You can lock your phone"
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", device)).firstMatch.exists)
        note.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testALostConnectionOffersNothingButPause() {
        let app = launch("ar", "offline")
        XCTAssertEqual(says(app, 0), "بانتظار الإنترنت. سيُكمل الرفع تلقائيًا. حُفظ ٤٢٪.")
        XCTAssertTrue(app.buttons["upload-pause-0"].exists)
        XCTAssertFalse(app.buttons["upload-resume-0"].exists)
    }

    @MainActor
    func testEveryUploadThatNeedsThePersonHasItsButton() {
        let app = launch("en", "needsYou")
        for (index, id) in [(0, "sign-in"), (1, "resume"), (2, "choose"), (3, "resume")] {
            let button = app.buttons["upload-\(id)-\(index)"]
            reveal(button, in: app)
            XCTAssertTrue(button.isHittable, "\(id) \(index)")
        }
        XCTAssertEqual(says(app, 3), "Your channel can’t take more videos right now. Try again in 5 hours.")
        app.buttons["upload-choose-2"].tap()
        XCTAssertTrue(app.buttons["Files"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testAnUploadThatWaitsForTheTermsLeadsToThem() {
        let app = launch("en", "terms")
        let read = app.buttons["upload-terms-5"]
        reveal(read, in: app)
        XCTAssertEqual(says(app, 5), "Agree to the Creator Terms to start this upload.")
        read.tap()
        XCTAssertTrue(read.waitForNonExistence(timeout: 10) || !read.isHittable, "the Terms are on the screen, above the list")
    }

    @MainActor
    func testAnUploadSaysHowProcessingEndedAndOpensItsEditor() {
        let app = launch("ar", "processed")
        XCTAssertEqual(says(app, 0), "اكتملت معالجة مرئيك.")
        XCTAssertEqual(says(app, 1), "تعذرت معالجة مرئيك.")
        XCTAssertEqual(says(app, 2), "حُذف هذا المرئي.")
        XCTAssertEqual(says(app, 3), "اكتمل الرفع. نجهّز المرئي الآن.")
        XCTAssertFalse(app.buttons["upload-edit-2"].exists, "a deleted video has no editor")
        let edit = app.buttons["upload-edit-0"]
        reveal(edit, in: app)
        XCTAssertEqual(unmarked(edit.label), "تعديل خطبة الجمعة: الصبر")
        edit.tap()
        XCTAssertTrue(element(app, "edit-title").waitForExistence(timeout: 20), "its editor opens")
    }

    @MainActor
    func testButtonsStandBelowEachOtherInTheLargestText() {
        // An iPad may have the room for both beside each other in any size.
        for largest in isPad ? [false] : [false, true] {
            let app = launch("en", "slow", largest: largest)
            for (first, second) in [("upload-files", "upload-photos"), ("upload-pause-new", "upload-pause-all")] {
                let (one, two) = (app.buttons[first], app.buttons[second])
                reveal(two, in: app)
                XCTAssertTrue(one.exists && two.exists)
                XCTAssertEqual(two.frame.minY >= one.frame.maxY, largest, second)
            }
            app.terminate()
        }
    }

    /// Review frames: every state in both languages, each theme asked for, and the largest text.
    @MainActor
    func testReviewFrames() throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for theme in themes.split(separator: ",").map(String.init) {
            for language in ["en", "ar"] {
                for state in Self.states {
                    let app = launch(language, state, theme: theme)
                    XCTAssertTrue(element(app, "upload-state-0").waitForExistence(timeout: 20))
                    let last = ["needsYou", "terms"].contains(state) ? 5 : state == "offline" ? 1 : state == "processed" ? 3 : 2
                    if state == "needsYou" { keep("\(state)-top-\(language)-\(theme)") }
                    reveal(element(app, "upload-state-\(last)"), in: app)
                    if last == 5 { app.swipeUp() }
                    keep("\(state)-\(language)-\(theme)")
                    app.terminate()
                }
                guard theme == "dark" else { continue }
                for state in ["slow", "needsYou"] {
                    let app = launch(language, state, theme: theme, largest: true)
                    for page in 1...(state == "slow" ? 4 : 7) {
                        keep("\(state)-largest-\(page)-\(language)")
                        app.swipeUp()
                    }
                    app.terminate()
                }
            }
        }
    }

    /// The three notifications as the system shows them, with the app off the screen.
    @MainActor
    func testReviewFramesOfTheNotifications() throws {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for language in ["en", "ar"] {
            // Nothing is tapped before the question is answered: XCTest would close it with "Don't Allow" to get at the app.
            let app = launch(language, "notices", opening: false)
            // Asked once per install, by whichever language comes first.
            let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN {'Allow', 'السماح'}")).firstMatch
            if allow.waitForExistence(timeout: 10) { allow.tap() }
            XCUIDevice.shared.press(.home)
            let words = language == "ar" ? "الرفع" : "upload"
            let banner = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", words))
            XCTAssertTrue(banner.firstMatch.waitForExistence(timeout: 20))
            // Notification Centre, with all three, once the banners are gone: a drag that starts on one moves only it.
            Thread.sleep(forTimeInterval: 25)
            let top = system.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.002))
            top.press(forDuration: 0.1, thenDragTo: system.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)))
            Thread.sleep(forTimeInterval: 2)
            keep("notifications-\(language)")
            XCUIDevice.shared.press(.home)
            app.terminate()
        }
    }
}
