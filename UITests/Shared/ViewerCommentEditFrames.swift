#if os(iOS) || os(macOS)
    import XCTest

    /// Where comments wait, the writer's own new text waits too: the row says that only they see it. Review frames, taken
    /// with `AUN_FRAME_THEMES` set (`review_frames = ViewerCommentEditFrames`).
    final class ViewerCommentEditFrames: XCTestCase {
        @MainActor func testAnEditThatWaits() throws {
            try XCTSkipUnless(ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil)
            continueAfterFailure = false
            for language in ["en", "ar"] {
                let app = StoreScreenshot.launch(
                    language, "dark",
                    extra: [
                        "-AUNFixtureSignedIn", "YES", "-AUNOpenVideo", "fixture-4", "-AUNWindowWidth", "1280",
                        "-AUNWindowHeight", "840", "-AUNWatchWindowHeight", "840",
                    ])
                activate(app.buttons["viewer-short-comments"].firstMatch)
                let text = app.staticTexts["comment-text-c-own"].firstMatch
                for _ in 0..<5 where !(text.exists && text.isHittable) { scroll(app) }
                activate(app.descendants(matching: .any)["comment-menu-c-own"].firstMatch)
                activate(app.descendants(matching: .any)["comment-edit-c-own"].firstMatch)
                let field =
                    app.textViews["comment-editor-field"].firstMatch.waitForExistence(timeout: 5)
                    ? app.textViews["comment-editor-field"].firstMatch : app.textFields["comment-editor-field"].firstMatch
                XCTAssertTrue(field.waitForExistence(timeout: 20))
                // Past the end of the line, so the new words follow the text
                let end = field.coordinate(withNormalizedOffset: CGVector(dx: language == "ar" ? 0.05 : 0.95, dy: 0.5))
                #if os(macOS)
                    end.click()
                #else
                    end.tap()
                #endif
                field.typeText(language == "ar" ? " درس نافع." : " A useful lesson.")
                let typed = NSPredicate(format: "value CONTAINS %@", language == "ar" ? "درس نافع." : "A useful lesson.")
                wait(for: [XCTNSPredicateExpectation(predicate: typed, object: field)], timeout: 10)
                activate(app.buttons["comment-editor-send"].firstMatch)
                let waits = app.descendants(matching: .any)["comment-edit-held-c-own"].firstMatch
                XCTAssertTrue(waits.waitForExistence(timeout: 10), app.debugDescription)
                XCTAssertFalse(app.descendants(matching: .any)["comment-held-c-own"].exists)
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                keep(app, "comment-edit-held-\(language)-dark")
                app.terminate()
            }
        }

        @MainActor private func scroll(_ app: XCUIApplication) {
            #if os(macOS)
                app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200)
            #else
                app.swipeUp(velocity: .slow)
            #endif
        }

        @MainActor private func activate(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 20))
            #if os(macOS)
                element.click()
            #else
                element.tap()
            #endif
        }

        @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
            #if os(macOS)
                let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                shot.name = "frame_mac_\(name)"
            #else
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
            #endif
            shot.lifetime = .keepAlways
            add(shot)
        }
    }
#endif
