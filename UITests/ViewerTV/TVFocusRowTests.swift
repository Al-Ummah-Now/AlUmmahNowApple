import XCTest

/// Rows of our own in place of the system's white pill: they still choose, switch and leave room for the focus.
final class TVFocusRowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testEnglishFiltersChooseAndSwitch() { checkFilters("en") }

    @MainActor
    func testArabicFiltersChooseAndSwitch() { checkFilters("ar") }

    @MainActor
    private func checkFilters(_ language: String) {
        let arabic = language == "ar"
        let date = arabic ? "تاريخ الرفع" : "Upload date"
        let today = arabic ? "اليوم" : "Today"
        let verified = arabic ? "الموثّق فقط" : "Verified only"
        let on = arabic ? "مُفعّل" : "On"
        let all = arabic ? "الكل" : "All"
        let (page, app) = open("filters", language)
        let dateRow = TVPage.Step.labelPrefix(en: date, ar: date)
        let verifiedRow = TVPage.Step.labelPrefix(en: verified, ar: verified)
        XCTAssertTrue(says(date, all, in: app), app.debugDescription)

        select(dateRow, page, app, language)
        select(.label(en: today, ar: today), page, app, language)
        XCTAssertTrue(says(date, today, in: app), app.debugDescription)
        select(verifiedRow, page, app, language)
        XCTAssertTrue(says(verified, on, in: app), app.debugDescription)

        select(.label(en: "Clear filters", ar: "مسح المرشحات"), page, app, language)
        XCTAssertTrue(says(date, all, in: app), app.debugDescription)
    }

    @MainActor
    func testTheFocusedPlaylistButtonKeepsClearOfTheNumber() {
        for language in ["en", "ar"] {
            let (page, app) = open("playlist-player", language)
            let next = app.buttons["playlist-player-next"]
            let number = app.staticTexts["playlist-player-position"]
            XCTAssertTrue(page.reach(.id("playlist-player-next"), in: app, language: language), app.debugDescription)
            TVPage.pause(1)
            let gap = language == "ar" ? number.frame.minX - next.frame.maxX : next.frame.minX - number.frame.maxX
            // The ring stands 9 points outside the button.
            XCTAssertGreaterThan(gap, 20, "\(language): \(next.frame) \(number.frame)")
            app.terminate()
        }
    }

    /// The remote stops at each comment, on a row as wide as the button above it.
    @MainActor
    func testTheRemoteStopsAtAComment() {
        for language in ["en", "ar"] {
            let (page, app) = open("short-comments", language)
            XCTAssertTrue(page.reach(.label(en: "Done", ar: "تم"), in: app, language: language), app.debugDescription)
            let width = TVPage.focused(app).frame.width
            let comment = TVPage.Step.labelPrefix(en: "Yusuf", ar: "يوسف")
            XCTAssertTrue(page.reach(comment, in: app, language: language), app.debugDescription)
            XCTAssertEqual(TVPage.focused(app).frame.width, width, accuracy: 2)
            app.terminate()
        }
    }

    /// Text that is longer than the screen can be read to its end, so the remote stops at it.
    @MainActor
    func testTheRemoteStopsAtAPostAndAtTheDetailsOfAStream() {
        for language in ["en", "ar"] {
            for (name, stop) in [("post", "text"), ("live", "details")] {
                let (page, app) = open(name, language)
                let step = TVFocusPage.all(language).first { $0.page.name == name }!.stops.first { $0.name == stop }!.step
                XCTAssertTrue(page.reach(step, in: app, language: language), "\(name): \(app.debugDescription)")
                // On the text itself, not on the page around it.
                XCTAssertLessThan(TVPage.focused(app).frame.height, app.windows.firstMatch.frame.height / 2)
                app.terminate()
            }
        }
    }

    /// Cancel has the focus first and closes the dialog; the page is as it was.
    @MainActor
    func testADialogStartsOnCancel() {
        for language in ["en", "ar"] {
            let (_, app) = open("dialog", language)
            let title = app.staticTexts["tv-dialog-title"]
            XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertEqual(TVPage.focused(app).label, language == "ar" ? "إلغاء" : "Cancel")
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(title.waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.buttons[language == "ar" ? "إزالة التكرارات" : "Remove duplicates"].exists)
            app.terminate()
        }
    }

    @MainActor
    private func open(_ name: String, _ language: String) -> (TVPage, XCUIApplication) {
        let page = TVFocusPage.all(language).first { $0.page.name == name }!.page
        let app = StoreScreenshot.launch(language, "dark", extra: page.arguments)
        XCTAssertTrue(page.open(app, language: language), app.debugDescription)
        return (page, app)
    }

    @MainActor
    private func select(_ step: TVPage.Step, _ page: TVPage, _ app: XCUIApplication, _ language: String) {
        XCTAssertTrue(page.reach(step, in: app, language: language), "\(step): \(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        TVPage.pause(2)
    }

    /// The row that starts with `name` also says `value`. A row holds a button or a switch, so the row itself is asked.
    @MainActor
    private func says(_ name: String, _ value: String, in app: XCUIApplication) -> Bool {
        app.cells.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", name, value))
            .firstMatch.waitForExistence(timeout: 10)
    }
}
