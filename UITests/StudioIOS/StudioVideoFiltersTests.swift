import XCTest

/// Videos' one filter bar (AlUmmahNow docs/studio/VIDEO-FILTERS.md) on fixtures. An iPad has the Filter menu, chips and
/// Clear all; an iPhone has one Filters (n) button and its sheet. The flow runs in Arabic; the review frames run with
/// `AUN_FRAME_THEMES` (for example `dark,light`) in both languages.
final class StudioVideoFiltersTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    private func launch(_ language: String, theme: String = "dark", filters: String? = nil, older: Bool = false)
        -> XCUIApplication
    {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                "-AUNFixtureFeaturesOff", older ? "contentAttention" : "", "-ApplePersistenceIgnoreState", "YES",
            ] + (filters.map { ["-AUNVideoFilters", $0] } ?? [])
        app.launch()
        let content = language == "ar" ? "المحتوى" : "Content"
        let candidates = [app.tabBars.buttons[content], app.buttons[content].firstMatch, app.cells[content].firstMatch]
        for _ in 0..<20 {
            if let target = candidates.first(where: { $0.exists && $0.isHittable }) {
                target.tap()
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(element(app, "content-filter-bar").waitForExistence(timeout: 20))
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func row(_ app: XCUIApplication, _ id: String) -> XCUIElement { element(app, "video-\(id)") }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(isPad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A label without the bidi isolates L10n puts around each argument and the Arabic chip's leading RTL mark.
    private func plain(_ label: String) -> String {
        label.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
            .replacingOccurrences(of: "\u{200F}", with: "")
    }

    /// A menu item by its label (SwiftUI menus become system menus; their items keep the label, not the identifier).
    @MainActor
    private func menuItem(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    /// Arabic: choose a filter, see its chip (or the phone's count), deselect it by choosing it again, remove one by
    /// its ×, and Clear all.
    @MainActor
    func testArabicFiltersChooseDeselectAndClear() {
        let app = launch("ar")
        XCTAssertTrue(row(app, "fixture-content-9").waitForExistence(timeout: 20), "All, the default, lists drafts too")
        if isPad {
            element(app, "filter-menu").tap()
            menuItem(app, "الظهور").tap()
            menuItem(app, "خاص").tap()
            let chip = element(app, "chip-visibility")
            XCTAssertTrue(chip.waitForExistence(timeout: 10))
            XCTAssertTrue(chip.label.contains("الظهور") || element(app, "chip-visibility-remove").exists)
            XCTAssertTrue(element(app, "filter-clear").exists, "Clear all shows once a filter is set")
            // Choosing the chosen value again sets it back to All.
            element(app, "filter-menu").tap()
            menuItem(app, "الظهور").tap()
            menuItem(app, "خاص").tap()
            XCTAssertTrue(chip.waitForNonExistence(timeout: 10))
            XCTAssertFalse(element(app, "filter-clear").exists, "no Clear all while nothing is set")
            // A status off All is a chip too; × takes it back to All.
            element(app, "filter-menu").tap()
            menuItem(app, "الحالة").tap()
            menuItem(app, "يحتاج إلى انتباه").tap()
            XCTAssertTrue(element(app, "chip-status").waitForExistence(timeout: 10))
            XCTAssertTrue(element(app, "attention-fixture-content-4-caption_failed").waitForExistence(timeout: 10))
            element(app, "chip-status-remove").tap()
            XCTAssertTrue(element(app, "chip-status").waitForNonExistence(timeout: 10))
        } else {
            let filters = element(app, "content-filters")
            XCTAssertEqual(plain(filters.label), "عوامل التصفية")
            filters.tap()
            XCTAssertTrue(element(app, "content-filter-sheet").waitForExistence(timeout: 10))
            element(app, "sheet-visibility-private").tap()
            element(app, "sheet-status-needs_attention").tap()
            element(app, "sheet-done").tap()
            XCTAssertTrue(filters.waitForExistence(timeout: 10))
            XCTAssertEqual(plain(filters.label), "عوامل التصفية (٢)")
            filters.tap()
            // Tapping the chosen pill again deselects it.
            element(app, "sheet-visibility-private").tap()
            element(app, "sheet-done").tap()
            XCTAssertEqual(plain(filters.label), "عوامل التصفية (١)")
            filters.tap()
            element(app, "sheet-clear").tap()
            element(app, "sheet-done").tap()
            XCTAssertEqual(plain(filters.label), "عوامل التصفية")
        }
        XCTAssertTrue(row(app, "fixture-content-9").waitForExistence(timeout: 10), "back to All")
    }

    /// Against a server from before Needs attention the list starts on Published and offers neither All nor it.
    @MainActor
    func testAnOlderServerStartsOnPublished() {
        let app = launch("en", older: true)
        XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "fixture-content-9").exists, "drafts are not in Published")
        if ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil { keep("older-en-dark") }
    }

    /// Review frames: no filters, the menu (iPad) or sheet (iPhone), three set, and Needs attention with its reasons.
    @MainActor
    func testReviewFrames() throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for theme in themes.split(separator: ",").map(String.init) {
            for language in ["en", "ar"] {
                let suffix = "\(language)-\(theme)"
                var app = launch(language, theme: theme)
                XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
                keep("1-none-\(suffix)")
                if isPad {
                    element(app, "filter-menu").tap()
                    menuItem(app, language == "ar" ? "الحالة" : "Status").tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                } else {
                    element(app, "content-filters").tap()
                    XCTAssertTrue(element(app, "content-filter-sheet").waitForExistence(timeout: 10))
                }
                keep("2-\(isPad ? "menu" : "sheet")-\(suffix)")
                app.terminate()

                app = launch(language, theme: theme, filters: "status=published&visibility=public&duration=long")
                XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
                keep("3-three-active-\(suffix)")
                if !isPad {
                    element(app, "content-filters").tap()
                    XCTAssertTrue(element(app, "content-filter-sheet").waitForExistence(timeout: 10))
                    keep("4-three-active-sheet-\(suffix)")
                }
                app.terminate()

                app = launch(language, theme: theme, filters: "status=needs_attention")
                XCTAssertTrue(element(app, "attention-fixture-content-4-caption_failed").waitForExistence(timeout: 20))
                keep("5-needs-attention-\(suffix)")
                app.terminate()
            }
        }
    }
}
