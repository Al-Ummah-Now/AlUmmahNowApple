import XCTest

/// A comment whose new text waits for the channel, on fixtures: both texts show, and when the writer changes it again
/// while the channel decides, nothing is published until the channel has read the newer text.
/// The review frames run with `AUN_FRAME_THEMES` (for example `dark`) in both languages.
final class HeldCommentsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let id = "fixture-held-edit"

    @MainActor
    private func launch(_ language: String, theme: String = "dark") -> XCUIApplication {
        let app = StoreScreenshot.launch(
            language, theme, extra: ["-AUNFixtureSignedIn", "YES", "-AUNFixtureEditedComment", "YES"])
        app.openStudioTab(named: language == "ar" ? "لوحة التحكم" : "Dashboard")
        let actions = app.buttons["held-actions-\(Self.id)"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["dashboard-recent"].firstMatch.waitForExistence(timeout: 30))
        for _ in 0..<6 where !(actions.exists && actions.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(actions.waitForExistence(timeout: 10), app.debugDescription)
        return app
    }

    @MainActor
    private func choose(_ item: String, in app: XCUIApplication, menu: String? = nil) {
        app.buttons["held-actions-\(Self.id)"].firstMatch.tap()
        let button = app.buttons["\(item)-\(Self.id)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
        if let menu { keep(menu) }
        button.tap()
    }

    @MainActor
    private func text(_ part: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func decide(_ language: String, theme: String, frames: Bool) {
        let app = launch(language, theme: theme)
        let isArabic = language == "ar"
        XCTAssertTrue(text(isArabic ? "النص الظاهر للجميع الآن" : "Everyone sees this text now", in: app).exists)
        if frames { keep("held-edit-\(language)-\(theme)") }
        choose("held-approve", in: app, menu: frames ? "held-menu-\(language)-\(theme)" : nil)
        let newer = text(isArabic ? "وأرفقت المراجع" : "with the references", in: app)
        XCTAssertTrue(newer.waitForExistence(timeout: 10), "the newer text shows and still waits")
        XCTAssertTrue(app.buttons["held-actions-\(Self.id)"].firstMatch.exists)
        if frames { keep("held-text-changed-\(language)-\(theme)") }
        choose(isArabic ? "held-keep-text" : "held-approve", in: app)
        XCTAssertTrue(app.buttons["held-actions-\(Self.id)"].firstMatch.waitForNonExistence(timeout: 10))
        if frames { keep("held-decided-\(language)-\(theme)") }
        app.terminate()
    }

    @MainActor
    func testANewerTextIsReadBeforeItIsApproved() {
        for language in ["en", "ar"] { decide(language, theme: "dark", frames: false) }
    }

    @MainActor
    func testFrames() throws {
        let themes = (ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] ?? "").split(separator: ",").map(String.init)
        try XCTSkipIf(themes.isEmpty, "review frames run from scripts/ci.sh frames")
        for language in ["en", "ar"] {
            decide(language, theme: "dark", frames: true)
            notifications(language)
        }
    }

    /// The bell's list with a comment on a post, one on a video and a changed one.
    @MainActor
    private func notifications(_ language: String) {
        let app = StoreScreenshot.launch(
            language, "dark", extra: ["-AUNFixtureSignedIn", "YES", "-AUNFixtureHeldNotifications", "YES"])
        let bell = app.buttons["notifications-bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 30), app.debugDescription)
        bell.tap()
        XCTAssertTrue(app.buttons["notification-fixture-commentEditHeld"].firstMatch.waitForExistence(timeout: 20))
        keep("held-notifications-\(language)-dark")
        app.terminate()
    }
}
