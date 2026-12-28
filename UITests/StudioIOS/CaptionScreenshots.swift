import XCTest

/// A video's caption versions on iPhone and iPad, opened from its edit page: the list, the editor of one version, the
/// translation of one, publishing and deleting one, runs among the versions, and a server that has no versions yet.
extension StoreScreenshots {
    @MainActor
    func testCaptionFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = openCaptions(language, theme)
                func shoot(_ index: Int, _ name: String, waitingFor id: String) {
                    shootCaptions(app, .init(language: language, theme: theme, index: index, name: name), waitingFor: id)
                }
                shoot(120, "versions", waitingFor: "version-ar-4")

                reveal("captions-show-all-ar", in: app).tap()
                reveal("version-ar-1", in: app)
                shoot(121, "all-versions", waitingFor: "version-ar-1")

                reveal("captions-transcribe-server", in: app)
                shoot(122, "new-version", waitingFor: "captions-transcribe-server")

                reveal("captions-translate", in: app).tap()
                XCTAssertTrue(part("translate-into-fr", in: app).waitForExistence(timeout: 15))
                part("translate-into-fr", in: app).tap()
                shoot(123, "translate", waitingFor: "translate-start")
                part("translate-cancel", in: app).tap()
                XCTAssertTrue(part("translate-start", in: app).waitForNonExistence(timeout: 10))

                reveal("version-more-ar-3", in: app, down: true).tap()
                shoot(124, "version-menu", waitingFor: "version-more-ar-3")
                closeMenu(in: app, showing: language == "ar" ? "نسخ المعرّف" : "Copy ID")

                reveal("version-more-ar-4", in: app, down: true).tap()
                let delete = app.buttons[language == "ar" ? "حذف" : "Delete"].firstMatch
                XCTAssertTrue(delete.waitForExistence(timeout: 10))
                delete.tap()
                shoot(129, "delete", waitingFor: "confirm-action")
                part("confirm-cancel", in: app).tap()
                XCTAssertTrue(part("confirm-action", in: app).waitForNonExistence(timeout: 10))

                reveal("version-publish-ar-4", in: app, down: true).tap()
                shoot(130, "published", waitingFor: "version-unpublish-ar-4")

                reveal("version-open-ar-3", in: app, down: true).tap()
                shoot(125, "editor", waitingFor: "cue-c1")
                app.terminate()

                let runs = openCaptions(language, theme, extra: ["-AUNFixtureCaptionRuns", "YES"])
                shootCaptions(
                    runs, .init(language: language, theme: theme, index: 126, name: "running"), waitingFor: "version-step-ar-5")
                reveal("version-retry-fr-1", in: runs)
                shootCaptions(
                    runs, .init(language: language, theme: theme, index: 127, name: "failed"), waitingFor: "version-retry-fr-1")
                runs.terminate()

                let older = openCaptions(language, theme, extra: ["-AUNFixtureCaptionDrafts", "YES"])
                shootCaptions(
                    older, .init(language: language, theme: theme, index: 128, name: "drafts"),
                    waitingFor: "captions-language-ar")
                older.terminate()
            }
        }
    }

    /// The first video's edit page, then Captions.
    @MainActor
    private func openCaptions(_ language: String, _ theme: String, extra: [String] = []) -> XCUIApplication {
        let app = launch(language, theme, scrollTo: nil, extra: extra)
        open(app, tab: language == "ar" ? "المحتوى" : "Content")
        XCTAssertTrue(part("video-fixture-content-1", in: app).waitForExistence(timeout: 20))
        part("video-fixture-content-1", in: app).tap()
        XCTAssertTrue(part("edit-title", in: app).waitForExistence(timeout: 20))
        reveal("edit-captions", in: app).tap()
        XCTAssertTrue(part("captions-language-ar", in: app).waitForExistence(timeout: 20))
        return app
    }

    /// Asked by its kind where that is known. Among elements of any kind, XCTest reads and logs every one of them until it
    /// meets the ID; on a long page and a busy runner that alone passed its 30 seconds, with the page complete.
    @MainActor
    private func part(_ id: String, in app: XCUIApplication) -> XCUIElement {
        let buttons = [
            "edit-captions", "captions-show-all-", "captions-transcribe-", "captions-translate", "translate-", "confirm-",
            "version-more-", "version-open-", "version-publish-", "version-unpublish-", "version-retry-",
        ]
        let kind: XCUIElement.ElementType =
            if id.hasPrefix("video-") { .staticText } else if buttons.contains(where: id.hasPrefix) { .button } else { .any }
        return app.descendants(matching: kind).matching(identifier: id).firstMatch
    }

    /// Taps beside an open menu until it is gone. A tap on the status bar does not always close one.
    @MainActor
    private func closeMenu(in app: XCUIApplication, showing item: String) {
        let open = app.buttons[item].firstMatch
        for _ in 0..<3 where open.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
            _ = open.waitForNonExistence(timeout: 5)
        }
        XCTAssertFalse(open.exists, "the menu is closed")
    }

    /// Scrolls the page until all of `id` is on screen, clear of the bars, or the page has no further to go.
    @MainActor
    @discardableResult
    private func reveal(_ id: String, in app: XCUIApplication, down: Bool = false) -> XCUIElement {
        let target = part(id, in: app)
        let frame = app.frame
        let room = frame.inset(by: UIEdgeInsets(top: 130, left: 0, bottom: 110, right: 0))
        var last: CGRect?
        for step in 0..<24 {
            let now = target.exists && target.isHittable ? target.frame : nil
            if let now, now == last || (room.minY <= now.minY && now.maxY <= room.maxY) { break }
            last = now
            // A lazy list has no element until its row is near, so go the way asked first, then back.
            let above = target.exists ? target.frame.midY < room.midY : (down != (step >= 12))
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.4 : 0.65))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.65 : 0.4))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(target.exists, id)
        return target
    }

    @MainActor
    private func shootCaptions(_ app: XCUIApplication, _ shot: StoreScreenshot.Shot, waitingFor id: String) {
        XCTAssertTrue(part(id, in: app).waitForExistence(timeout: 20), id)
        // Frames of parts of a long page: rows may pass its edges.
        StoreScreenshot.capture(app, self, shot, checksEdges: false)
    }
}
