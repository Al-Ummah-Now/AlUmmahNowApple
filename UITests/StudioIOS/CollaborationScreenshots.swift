import XCTest

/// Studio's collaborations on iPhone, iPad and Mac: the field on a video and on an upload, the invitations with their
/// preview, the joined videos, the settings, and the pages as they are with the feature off.
extension StoreScreenshots {
    @MainActor
    func testCollaborationScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        executionTimeAllowance = 1500
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let frames = CollaborationFrames(test: self, language: language, theme: theme)
                invitations(frames)
                // Light has the invitations; dark has every page.
                guard theme == "dark" else { continue }
                field(frames)
                upload(frames)
                joined(frames)
                states(frames)
                settings(frames)
                switchedOff(frames)
            }
        }
    }

    @MainActor
    private func start(_ frames: CollaborationFrames, _ extra: [String] = [], on: Bool = true) -> XCUIApplication {
        let extra = extra + (on ? ["-AUNFixtureCollaborations", "YES"] : [])
        #if os(macOS)
            return launch(frames.language, frames.theme, height: 800, extra: extra)
        #else
            return launch(frames.language, frames.theme, scrollTo: nil, extra: extra)
        #endif
    }

    @MainActor
    private func openContent(_ frames: CollaborationFrames, _ extra: [String] = [], on: Bool = true) -> XCUIApplication {
        let app = start(frames, extra, on: on)
        #if os(macOS)
            frames.press(app, "section-content")
        #else
            open(app, tab: frames.language == "ar" ? "المحتوى" : "Content")
        #endif
        return app
    }

    /// A tap on the card's Edit opens a video; the Mac's list opens it with a double click.
    @MainActor
    private func openVideo(_ frames: CollaborationFrames, _ app: XCUIApplication) {
        #if os(macOS)
            frames.wait(app, "content-card-fixture-content-1")
            // A window still drawing its cards can miss the click
            for _ in 0..<4 where !frames.element(app, "edit-title").exists {
                frames.element(app, "content-card-fixture-content-1").doubleClick()
                _ = frames.element(app, "edit-title").waitForExistence(timeout: 15)
            }
            frames.wait(app, "edit-title")
        #else
            frames.press(app, "edit-fixture-content-1")
        #endif
    }

    @MainActor
    private func openCollaborations(_ frames: CollaborationFrames, _ extra: [String] = []) -> XCUIApplication {
        let app = openContent(frames, extra)
        frames.press(app, "content-tab-collaborations")
        frames.wait(app, "collab-view-invitations")
        return app
    }

    @MainActor
    private func invitations(_ frames: CollaborationFrames) {
        let app = openCollaborations(frames)
        frames.shoot(app, 80, "invitations", waitingFor: "collaboration-fixture-invited-1")
        guard frames.theme == "dark" else { return app.terminate() }
        frames.press(app, "collab-preview-fixture-invited-1")
        frames.shoot(app, 81, "preview", waitingFor: "collab-preview")
        frames.press(app, "collab-preview-done")
        frames.press(app, "collab-decline", in: "collaboration-fixture-invited-1")
        frames.shoot(app, 82, "decline", waitingFor: "collab-refuse")
        frames.press(app, "confirm-cancel")
        frames.press(app, "collab-accept", in: "collaboration-fixture-invited-1")
        frames.shoot(app, 83, "accepted", waitingFor: "collab-message")
        app.terminate()
    }

    /// The states of a saved list, a search, and a channel that takes no invitations.
    @MainActor
    private func field(_ frames: CollaborationFrames) {
        let app = openContent(frames)
        openVideo(frames, app)
        frames.reveal(app, "collab-search")
        frames.build(app, "collab-row-fixture-study-circle")
        frames.shoot(app, 84, "field", waitingFor: "collab-row-fixture-study-circle")
        frames.type(app, "collab-search", frames.language == "ar" ? "أسئلة" : "Community")
        frames.build(app, "collab-found-fixture-community")
        frames.shoot(app, 85, "search", waitingFor: "collab-found-fixture-community")
        frames.press(app, "collab-found-fixture-community")
        frames.press(app, "edit-save")
        frames.shoot(app, 86, "refused", waitingFor: "collab-message")
        frames.reveal(app, "collab-state-refused")
        frames.shoot(app, 95, "refused-row", waitingFor: "collab-state-refused")
        app.terminate()
    }

    @MainActor
    private func upload(_ frames: CollaborationFrames) {
        let app = start(frames, ["-AUNSampleVideos", "1"])
        #if os(macOS)
            frames.press(app, "section-upload")
        #else
            app.openUpload(frames.language)
        #endif
        frames.reveal(app, "collab-search")
        frames.type(app, "collab-search", frames.language == "ar" ? "السيرة" : "Seerah")
        frames.build(app, "collab-found-fixture-seerah")
        frames.press(app, "collab-found-fixture-seerah")
        frames.build(app, "collab-row-fixture-seerah")
        frames.shoot(app, 87, "upload", waitingFor: "collab-row-fixture-seerah")
        app.terminate()
    }

    @MainActor
    private func joined(_ frames: CollaborationFrames) {
        let app = openCollaborations(frames)
        frames.press(app, "collab-view-joined")
        frames.shoot(app, 88, "joined", waitingFor: "collaboration-fixture-joined-1")
        frames.press(app, "collab-analytics-fixture-joined-1")
        frames.shoot(app, 96, "analytics", waitingFor: "video-retention")
        frames.press(app, "collab-analytics-done")
        frames.press(app, "collab-leave-fixture-joined-1")
        frames.shoot(app, 89, "leave", waitingFor: "confirm-action")
        frames.press(app, "confirm-action")
        frames.shoot(app, 90, "left", waitingFor: "collab-message")
        app.terminate()
    }

    @MainActor
    private func states(_ frames: CollaborationFrames) {
        let empty = openCollaborations(frames, ["-AUNFixtureCollaborationsLoad", "empty"])
        frames.shoot(empty, 91, "empty", waitingFor: "collab-empty")
        empty.terminate()
        let failed = openCollaborations(frames, ["-AUNFixtureCollaborationsLoad", "failing"])
        let retry = failed.buttons[frames.language == "ar" ? "إعادة المحاولة" : "Try again"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 20), failed.debugDescription)
        frames.shoot(failed, 92, "failed", waitingFor: "collab-view-invitations")
        failed.terminate()
    }

    @MainActor
    private func settings(_ frames: CollaborationFrames) {
        let app = openCollaborations(frames)
        frames.press(app, "collab-settings")
        frames.shoot(app, 93, "settings", waitingFor: "collab-audience-anyone")
        app.terminate()
    }

    /// Videos without the tabs, and a video's page without the field.
    @MainActor
    private func switchedOff(_ frames: CollaborationFrames) {
        let app = openContent(frames, on: false)
        frames.wait(app, "content-card-fixture-content-1")
        XCTAssertFalse(frames.element(app, "content-tab-collaborations").exists)
        frames.shoot(app, 94, "off", waitingFor: "content-card-fixture-content-1")
        openVideo(frames, app)
        frames.wait(app, "edit-title")
        for _ in 0..<4 { frames.scroll(app) }
        XCTAssertFalse(frames.element(app, "collab-field").exists)
        XCTAssertFalse(frames.element(app, "collab-search").exists)
        app.terminate()
    }
}

/// The steps between the frames, the same on a touch screen and the Mac.
@MainActor
private struct CollaborationFrames {
    let test: XCTestCase
    let language: String
    let theme: String

    func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func wait(_ app: XCUIApplication, _ identifier: String) {
        XCTAssertTrue(element(app, identifier).waitForExistence(timeout: 20), "\(identifier)\n\(app.debugDescription)")
    }

    func shoot(_ app: XCUIApplication, _ index: Int, _ name: String, waitingFor identifier: String) {
        wait(app, identifier)
        StoreScreenshot.capture(
            app, test, .init(language: language, theme: theme, index: index, name: "collab-\(name)"), checksEdges: false)
    }

    func press(_ app: XCUIApplication, _ identifier: String, in container: String? = nil) {
        let target =
            container.map { element(app, $0).descendants(matching: .any).matching(identifier: identifier).firstMatch }
            ?? element(app, identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 20), "\(identifier)\n\(app.debugDescription)")
        for _ in 0..<8 where !target.isHittable { scroll(app) }
        #if os(macOS)
            target.click()
        #else
            target.tap()
        #endif
    }

    /// A phone's form has not built a row that lies under its lower edge: this brings it in. Nothing moves where it is in view.
    func build(_ app: XCUIApplication, _ identifier: String) {
        _ = element(app, identifier).waitForExistence(timeout: 8)
        if !element(app, identifier).exists || !isInView(app, identifier) { reveal(app, identifier) }
    }

    /// Scrolls the page down until the control is there and can be pressed; a form builds its rows as they come.
    func reveal(_ app: XCUIApplication, _ identifier: String) {
        _ = element(app, identifier).waitForExistence(timeout: 5)
        for _ in 0..<12 where !(element(app, identifier).exists && isInView(app, identifier)) { scroll(app) }
        XCTAssertTrue(element(app, identifier).isHittable, "\(identifier)\n\(app.debugDescription)")
    }

    /// The Mac calls a control under a sheet's buttons hittable; a click there lands on the buttons.
    private func isInView(_ app: XCUIApplication, _ identifier: String) -> Bool {
        let target = element(app, identifier)
        guard target.isHittable else { return false }
        #if os(macOS)
            let page = app.scrollViews.containing(NSPredicate(format: "identifier == %@", identifier)).allElementsBoundByIndex
            return page.allSatisfy { $0.frame.contains(target.frame) }
        #else
            return true
        #endif
    }

    func scroll(_ app: XCUIApplication) {
        #if os(macOS)
            // A sheet lies over the window's middle, a page fills its right side: this point is on both.
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.6))
                .scroll(byDeltaX: 0, deltaY: -240)
        #else
            // With the keyboard up, an iPad's card ends above the middle's lower third
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -260)), withVelocity: .slow,
                thenHoldForDuration: 0.2)
        #endif
    }

    func type(_ app: XCUIApplication, _ identifier: String, _ text: String) {
        let field = element(app, identifier)
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<4 {
            press(app, identifier)
            let ready = XCTNSPredicateExpectation(predicate: focused, object: field)
            if XCTWaiter.wait(for: [ready], timeout: 6) == .completed { break }
        }
        field.typeText(text)
    }
}
