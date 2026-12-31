#if os(iOS) || os(macOS)
    import XCTest

    /// Every sheet of the viewer that is written in: Cancel asks "Discard changes?", "Keep editing" leaves the text where
    /// it is, and "Discard" closes the sheet. On iPhone, iPad and Mac, in both languages.
    final class ViewerDraftQuestionTests: XCTestCase {
        override func setUp() { continueAfterFailure = false }

        @MainActor func testANewReply() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-comments")
                page.press("comment-reply-c-2")
                // The first comment asks for the community terms.
                page.press("terms-accept")
                page.write("comment-editor-field", "Same here.", "وأنا كذلك.")
                page.cancelAsks("comment-editor-cancel", holds: "comment-editor-field", picture: "discard-reply")
            }
        }

        @MainActor func testAChangedComment() {
            // A Short: it opens in the tall player.
            each(["-AUNOpenVideo", "fixture-4"]) { page in
                page.press("viewer-short-comments")
                XCTAssertTrue(page.part("comments-count").waitForExistence(timeout: 20), page.app.debugDescription)
                page.bring("comment-menu-c-own", above: "comments-done")
                page.press("comment-menu-c-own")
                page.press("comment-edit-c-own")
                page.write("comment-editor-field", " A useful lesson.", " درس نافع.")
                page.cancelAsks("comment-editor-cancel", holds: "comment-editor-field", picture: "discard-comment-edit")
            }
        }

        @MainActor func testANewComment() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-comments")
                page.write("comment-field", "Thank you for this reminder.", "شكرًا على هذه التذكرة.")
                page.cancelAsks("comments-done", holds: "comment-field", picture: "discard-comment")
            }
        }

        @MainActor func testAReportsNote() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-comments")
                page.press("comment-menu-c-2")
                page.press("comment-report-c-2")
                XCTAssertTrue(page.part("report-send").waitForExistence(timeout: 20), page.app.debugDescription)
                page.bring("report-details")
                page.write("report-details", "It is not about the video.", "لا علاقة له بالمرئي.")
                page.cancelAsks("report-done", holds: "report-details", picture: "discard-report")
            }
        }

        @MainActor func testANewPlaylistWhileSaving() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-save")
                page.press("save-new-playlist")
                page.write("save-new-title", "Ramadan nights", "ليالي رمضان")
                page.cancelAsks("save-done", holds: "save-new-title", picture: "discard-save-playlist")
            }
        }

        @MainActor func testANewPlaylist() {
            each([]) { page in
                page.openPlaylists()
                page.press("playlists-new")
                page.write("playlists-new-title", "Ramadan nights", "ليالي رمضان")
                page.cancelAsks("playlists-new-cancel", holds: "playlists-new-title", picture: "discard-playlist")
            }
        }

        #if os(iOS)
            /// Pulling the sheet down closes it only while nothing is written in it. The page behind refreshes on a
            /// pull, and the sheet once took the pull for that and stayed open.
            @MainActor func testAPullClosesOnlyAnEmptyForm() {
                each([]) { page in
                    page.openPlaylists()
                    page.press("playlists-new")
                    page.write("playlists-new-title", "Ramadan nights", "ليالي رمضان")
                    page.pullDown("playlists-new-title")
                    XCTAssertFalse(page.part("playlists-new-title").waitForNonExistence(timeout: 3), "the text is lost")
                    page.cancelAsks("playlists-new-cancel", holds: "playlists-new-title", picture: nil)

                    page.press("playlists-new")
                    XCTAssertTrue(page.part("playlists-new-title").waitForExistence(timeout: 10))
                    page.pullDown("playlists-new-title")
                    XCTAssertTrue(page.part("playlists-new-title").waitForNonExistence(timeout: 10), page.app.debugDescription)
                }
            }
        #endif

        @MainActor func testANewPost() {
            each([]) { page in
                for id in ["account-button", "acting-as", "identity-fixture-channel"] { page.press(id) }
                XCTAssertTrue(page.part("identity-fixture-channel-2").waitForNonExistence(timeout: 10))
                page.press("account-done")
                page.press(page.app.buttons[page.isArabic ? "شاهد الآن" : "Watch now"].firstMatch)
                XCTAssertTrue(page.part("watch-channel-link").waitForExistence(timeout: 20))
                page.bring("watch-channel-link")
                page.press("watch-channel-link")
                let posts = page.part("viewer-channel-tab-posts")
                let more = page.part("viewer-channel-tab-more")
                XCTAssertTrue(posts.waitForExistence(timeout: 10) || more.exists)
                if !(posts.exists && posts.isHittable) { page.press("viewer-channel-tab-more") }
                page.press("viewer-channel-tab-posts")
                XCTAssertTrue(page.part("post-new").waitForExistence(timeout: 20))
                page.bring("post-new")
                page.press("post-new")
                page.write("post-draft", "A new lesson tonight.", "درس جديد مساء اليوم.")
                page.cancelAsks("post-cancel", holds: "post-draft", picture: "discard-post")
            }
        }

        @MainActor private func each(_ extra: [String], _ body: (Page) -> Void) {
            for language in ["en", "ar"] {
                let app = StoreScreenshot.launch(
                    language, "dark",
                    extra: [
                        // A Mac window that fits the smallest screen the tests run on, 1024 by 768.
                        "-AUNFixtureSignedIn", "YES", "-AUNWindowWidth", "1000", "-AUNWindowHeight", "680",
                        "-AUNWatchWindowHeight", "680",
                    ] + extra)
                body(Page(test: self, app: app, isArabic: language == "ar"))
                app.terminate()
            }
        }

        @MainActor private struct Page {
            let test: XCTestCase
            let app: XCUIApplication
            let isArabic: Bool

            func part(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

            func press(_ id: String) { press(part(id)) }

            func openPlaylists() {
                #if os(macOS)
                    press("library-button")
                #else
                    let tab = app.tabBars.buttons[isArabic ? "المزيد" : "More"]
                    if tab.waitForExistence(timeout: 5) {
                        tab.tap()
                    } else {
                        let sidebar = app.navigationBars.buttons["Show Sidebar"]
                        if !part("section-more").exists, sidebar.exists { sidebar.tap() }
                        press("section-more")
                    }
                    press("more-library")
                #endif
                press("library-playlists")
            }

            func press(_ element: XCUIElement) {
                XCTAssertTrue(element.waitForExistence(timeout: 30), "\(element)\n\(app.debugDescription)")
                #if os(macOS)
                    element.click()
                #else
                    element.tap()
                #endif
            }

            /// Scrolls the page that holds the part, or the sheet in front, until the part can be pressed.
            /// A Mac calls a part that lies under the bar of its sheet hittable, and the click goes to the bar:
            /// `bar` names a button of that bar, and the part has to stand above it.
            func bring(_ id: String, above bar: String? = nil) {
                let part = part(id)
                func isClear() -> Bool {
                    guard part.exists, part.isHittable else { return false }
                    #if os(macOS)
                        if let bar { return part.frame.maxY < self.part(bar).frame.minY - 12 }
                    #endif
                    return true
                }
                for _ in 0..<12 where !isClear() {
                    #if os(macOS)
                        let around = app.scrollViews.containing(.any, identifier: id).firstMatch
                        let page = around.exists ? around : app.sheets.scrollViews.firstMatch
                        page.scroll(byDeltaX: 0, deltaY: -120)
                    #else
                        app.swipeUp(velocity: .slow)
                    #endif
                }
            }

            #if os(iOS)
                /// From the page of the sheet, just above the first field. A sheet at its full height may stop
                /// halfway on the first pull, and only the second one closes it.
                func pullDown(_ field: String) {
                    for _ in 0..<2 where part(field).exists {
                        let title = part(field).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                            .withOffset(CGVector(dx: 0, dy: -50))
                        title.press(
                            forDuration: 0.05, thenDragTo: title.withOffset(CGVector(dx: 0, dy: 500)),
                            withVelocity: .fast, thenHoldForDuration: 0)
                        if part(field).waitForNonExistence(timeout: 3) { return }
                    }
                }
            #endif

            /// A field of several lines is a text view on some systems and a text field on others.
            private func field(_ id: String) -> XCUIElement {
                let view = app.textViews[id].firstMatch
                return view.exists ? view : app.textFields[id].firstMatch
            }

            func write(_ id: String, _ english: String, _ arabic: String) {
                press(id)
                field(id).typeText(isArabic ? arabic : english)
            }

            /// A Mac shows its question as a sheet; its buttons stand on the Touch Bar as well.
            private func answer(_ title: String) -> XCUIElement {
                #if os(macOS)
                    app.sheets.buttons[title].firstMatch
                #else
                    app.alerts.buttons[title].firstMatch
                #endif
            }

            func cancelAsks(_ cancel: String, holds id: String, picture: String?) {
                let keep = answer(isArabic ? "متابعة التعديل" : "Keep editing")
                let discard = answer(isArabic ? "تجاهل" : "Discard")
                let written = field(id).value as? String
                XCTAssertFalse((written ?? "").isEmpty, "\(id) holds nothing")

                press(cancel)
                XCTAssertTrue(keep.waitForExistence(timeout: 10), "no question\n\(app.debugDescription)")
                // It stays until it is answered: a sheet that is built again takes the question and the text with it.
                XCTAssertFalse(keep.waitForNonExistence(timeout: 2), "the question went by itself\n\(app.debugDescription)")
                if let picture { take(picture) }
                press(keep)
                XCTAssertTrue(keep.waitForNonExistence(timeout: 10), app.debugDescription)
                XCTAssertTrue(field(id).waitForExistence(timeout: 5), app.debugDescription)
                XCTAssertEqual(field(id).value as? String, written, "the text is lost")

                press(cancel)
                press(discard)
                XCTAssertTrue(part(cancel).waitForNonExistence(timeout: 10), app.debugDescription)
            }

            private func take(_ name: String) {
                let end = "\(name)-\(isArabic ? "ar" : "en")-dark"
                #if os(macOS)
                    let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                    shot.name = "frame_mac_\(end)"
                #else
                    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(end)"
                #endif
                shot.lifetime = .keepAlways
                test.add(shot)
            }
        }
    }
#endif
