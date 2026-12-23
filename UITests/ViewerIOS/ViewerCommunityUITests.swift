import XCTest

/// The signed-in viewer writes on fixtures (no network): comments on the watch page, the channel page with its posts
/// and poll, and the live chat composer with slow mode. The first write asks for the community terms once.
final class ViewerCommunityUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark", "-AUNFixtureSignedIn", "YES",
            ] + extra
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func element(_ app: XCUIApplication, prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
    }

    /// Scrolls the page until the element's centre is on screen, clear of the header and the home indicator. An
    /// element outside the page's laid-out part reports an infinite frame, and one found by identifier alone can be a
    /// hittable wrapper while the control itself is still off screen, so this checks the frame, not `isHittable`.
    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, tries limit: Int = 12) {
        let window = app.windows.firstMatch
        func onScreen() -> Bool {
            guard element.exists else { return false }
            let frame = element.frame
            guard frame.minY.isFinite, frame.minX.isFinite, !frame.isEmpty else { return false }
            // Clear of the navigation bar at the top and the home indicator at the bottom. The last row of a page
            // cannot scroll higher than the bottom edge, so the bottom margin stays small.
            let visible = window.frame.inset(by: UIEdgeInsets(top: 100, left: 0, bottom: 40, right: 0))
            return visible.contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        // The app, not `scrollViews.firstMatch`: after a push that can be the page underneath, off screen. A lazy list
        // builds a row only once it scrolls near, so a missing element means swiping on.
        var tries = 0
        while !onScreen() && tries < limit {
            let frame = element.frame
            if element.exists, frame.minY.isFinite, frame.midY < window.frame.midY {
                app.swipeDown(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
            tries += 1
        }
        XCTAssertTrue(onScreen(), "\(element) is on screen")
    }

    /// The comments open in a sheet from the Comments button beside Like and Save.
    @MainActor
    private func openComments(_ app: XCUIApplication) {
        let button = element(app, "watch-comments")
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.tap()
        XCTAssertTrue(element(app, "comments-count").waitForExistence(timeout: 20))
    }

    @MainActor
    private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    /// Accepts the community terms if the sheet asks (once per account and version).
    @MainActor
    private func acceptTermsIfAsked(_ app: XCUIApplication) {
        let accept = element(app, "terms-accept")
        if accept.waitForExistence(timeout: 5) {
            XCTAssertTrue(element(app, "terms-sheet").exists)
            accept.tap()
        }
    }

    /// The text input itself: a multi-line field is a text view, a one-line field a text field. The query by any type
    /// can return an `Other` wrapper with the same identifier, which takes no keyboard focus.
    @MainActor
    private func input(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let view = app.textViews[id]
        return view.waitForExistence(timeout: 2) ? view : app.textFields[id]
    }

    @MainActor
    private func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    /// The channel page's Posts tab: in the row of tabs, or under the row's More menu where the row is narrow.
    @MainActor
    private func openPostsTab(_ app: XCUIApplication) {
        let posts = element(app, "viewer-channel-tab-posts")
        let more = element(app, "viewer-channel-tab-more")
        XCTAssertTrue(eventually(20) { posts.exists || more.exists })
        if !posts.isHittable, more.exists { more.tap() }
        XCTAssertTrue(posts.waitForExistence(timeout: 10))
        posts.tap()
        XCTAssertTrue(element(app, "channel-posts").waitForExistence(timeout: 20))
    }

    @MainActor
    func testCommentsChannelPageAndLiveChat() {
        let app = launch("en", ["-AUNOpenVideo", "fixture-1"])
        XCTAssertTrue(element(app, "watch-like").waitForExistence(timeout: 30))
        openComments(app)
        reveal(input(app, "comment-field"), in: app)
        let field = input(app, "comment-field")
        XCTAssertTrue(element(app, "comments-count").exists)
        XCTAssertTrue(element(app, "comment-c-2").exists)

        // Post a comment: the terms come first, then it shows at the top of the list. A tap in the room above the
        // letters, still inside the line, starts typing.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: -12)).tap()
        field.typeText("A kind reminder, thank you")
        element(app, "comment-send").tap()
        acceptTermsIfAsked(app)
        let mine = element(app, prefix: "comment-text-mine-")
        XCTAssertTrue(mine.waitForExistence(timeout: 10))
        XCTAssertEqual(mine.label, "A kind reminder, thank you")

        // Like someone else's comment.
        let like = element(app, "comment-like-c-2")
        reveal(like, in: app)
        like.tap()
        XCTAssertTrue(eventually { like.isSelected })

        // Reply to it through the editor sheet: no second terms sheet.
        element(app, "comment-reply-c-2").tap()
        let editor = input(app, "comment-editor-field")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        type("Agreed", into: editor)
        element(app, "comment-editor-send").tap()
        XCTAssertFalse(element(app, "terms-sheet").waitForExistence(timeout: 2))
        XCTAssertTrue(eventually { !editor.exists })

        // Edit, then delete our own comment.
        let mineID = String(mine.identifier.dropFirst("comment-text-".count))
        let menu = element(app, "comment-menu-\(mineID)")
        reveal(menu, in: app)
        menu.tap()
        element(app, "comment-edit-\(mineID)").tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText(" (edited)")
        element(app, "comment-editor-send").tap()
        XCTAssertTrue(eventually { self.element(app, "comment-text-\(mineID)").label.hasSuffix("(edited)") })
        menu.tap()
        element(app, "comment-delete-\(mineID)").tap()
        let confirm = element(app, "comment-delete-confirm")
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(eventually { !self.element(app, "comment-\(mineID)").exists })

        // Report and block someone else: reported, the report sheet opens; blocked, their comments go.
        let otherMenu = element(app, "comment-menu-c-2")
        reveal(otherMenu, in: app)
        otherMenu.tap()
        XCTAssertTrue(element(app, "comment-report-c-2").waitForExistence(timeout: 5))
        element(app, "comment-block-c-2").tap()
        let blockIt = element(app, "block-confirm-action")
        XCTAssertTrue(blockIt.waitForExistence(timeout: 10))
        blockIt.tap()
        XCTAssertTrue(eventually { !self.element(app, "comment-c-2").exists })

        // The channel page from the watch page: the posts tab, a like, a poll vote and the post's comments.
        element(app, "comments-done").tap()
        XCTAssertTrue(eventually { !self.element(app, "comments-sheet").exists })
        let channel = element(app, "watch-channel-link")
        reveal(channel, in: app)
        channel.tap()
        openPostsTab(app)
        let postLike = element(app, "post-like-post-2")
        reveal(postLike, in: app)
        postLike.tap()
        XCTAssertTrue(eventually { postLike.isSelected })
        let vote = element(app, "poll-option-o1")
        if !vote.isHittable { app.swipeDown() }
        XCTAssertTrue(vote.waitForExistence(timeout: 5))
        vote.tap()
        XCTAssertTrue(element(app, "poll-result-o1").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "poll-total-post-1").exists)
        element(app, "post-comments-post-1").tap()
        XCTAssertTrue(element(app, "comment-field").waitForExistence(timeout: 10))
        let postField = input(app, "comment-field")
        type("Patience, always", into: postField)
        element(app, "comment-send").tap()
        XCTAssertTrue(element(app, prefix: "comment-text-mine-").waitForExistence(timeout: 10))
        element(app, "post-comments-done").tap()
    }

    @MainActor
    func testLiveChatSlowMode() {
        let app = launch("en", ["-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live, "-AUNFixtureSlowMode", "30"])
        XCTAssertTrue(element(app, "chat-field").waitForExistence(timeout: 30))
        let field = input(app, "chat-field")
        XCTAssertTrue(element(app, "chat-slow-mode").exists)
        type("Assalamu alaykum", into: field)
        element(app, "chat-send").tap()
        acceptTermsIfAsked(app)
        XCTAssertTrue(element(app, "live-chat-message-mine-1").waitForExistence(timeout: 10))
        // Slow mode: the next message waits, with a countdown instead of the send button.
        XCTAssertTrue(element(app, "chat-cooldown").waitForExistence(timeout: 5))
    }

    @MainActor
    func testTermsCommentAndChatInArabic() {
        let app = launch("ar", ["-AUNOpenVideo", "fixture-1"])
        XCTAssertTrue(element(app, "watch-like").waitForExistence(timeout: 30))
        openComments(app)
        reveal(input(app, "comment-field"), in: app)
        let field = input(app, "comment-field")
        type("جزاكم الله خيرًا", into: field)
        element(app, "comment-send").tap()

        // The terms sheet, in Arabic, with no Latin letters or ASCII digits.
        let accept = element(app, "terms-accept")
        XCTAssertTrue(accept.waitForExistence(timeout: 10))
        let respect = element(app, "terms-respect")
        XCTAssertTrue(respect.exists)
        XCTAssertNil(respect.label.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")))
        accept.tap()
        let mine = element(app, prefix: "comment-text-mine-")
        XCTAssertTrue(mine.waitForExistence(timeout: 10))
        XCTAssertEqual(mine.label, "جزاكم الله خيرًا")
        // Right to left: the comment's text starts at the trailing side of the screen.
        XCTAssertGreaterThan(mine.frame.maxX, app.frame.midX)

        // A chat message in the same language.
        app.terminate()
        let live = launch("ar", ["-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live])
        XCTAssertTrue(element(live, "chat-field").waitForExistence(timeout: 30))
        let chat = input(live, "chat-field")
        type("السلام عليكم", into: chat)
        element(live, "chat-send").tap()
        // Terms live in memory under fixtures, so a new launch asks again.
        acceptTermsIfAsked(live)
        XCTAssertTrue(element(live, "live-chat-message-mine-1").waitForExistence(timeout: 10))
    }
}
