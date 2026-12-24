import XCTest

/// The channel's Permissions page, the invitations and leaving, on iPhone, iPad and Mac. On the Mac, Permissions is a
/// sidebar section; elsewhere it opens over Studio.
extension StoreScreenshots {
    @MainActor
    func testTeamScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let frames = TeamFrames(test: self, language: language, theme: theme)
                ownerFrames(frames)
                otherTeamFrames(frames)
                invitationFrames(frames)
            }
        }
    }

    /// The owner's page: the team, the invite form, its answers beside their control, removing someone, and the log.
    @MainActor
    private func ownerFrames(_ frames: TeamFrames) {
        let team = openTeam(frames)
        frames.shoot(team, 60, "team-owner", waitingFor: "team-member-fixture-admin")
        frames.press(team, "team-remove-fixture-editor")
        frames.shoot(team, 61, "team-remove", waitingFor: "confirm-action")
        frames.press(team, "confirm-cancel")
        #if os(macOS)
            // The Mac's window ends the frame: at this height the whole form fits above it, with whole rows at the top.
            team.terminate()
            inviteFrames(frames, openTeam(frames, height: 830))
        #else
            inviteFrames(frames, team)
        #endif

        let log = openTeam(frames)
        frames.openActivity(log)
        frames.shoot(log, 65, "team-activity", waitingFor: "team-activity-fixture-activity-1")
        log.terminate()
    }

    @MainActor
    private func inviteFrames(_ frames: TeamFrames, _ team: XCUIApplication) {
        frames.reveal(team, "team-invite-send")
        frames.shoot(team, 62, "team-invite", waitingFor: "team-invite-form")
        frames.type(team, "@hu")
        #if os(iOS)
            frames.checkAboveKeyboard(team, "team-suggestion-huda")
        #endif
        // Moving the page would close the keyboard.
        frames.shoot(team, 63, "team-suggestions", waitingFor: "team-suggestion-huda", movesPage: false)
        // Huda is already on the pending list, so the server refuses a second invitation.
        frames.press(team, "team-suggestion-huda")
        frames.reveal(team, "team-invite-send")
        frames.press(team, "team-invite-send")
        frames.shoot(team, 64, "team-refused", waitingFor: "team-invite-message")
        team.terminate()
    }

    @MainActor
    private func otherTeamFrames(_ frames: TeamFrames) {
        // An admin manages editors and moderators only, and can leave.
        // The Mac's window ends below the second invitation.
        let admin = openTeam(
            frames, height: 784, extra: ["-AUNFixtureChannelRole", "admin", "-AUNFixtureTeamRefusal", "rate_limited"])
        frames.reveal(admin, "team-cancel-fixture-invite-1")
        frames.press(admin, "team-cancel-fixture-invite-1")
        #if os(iOS)
            // On an iPad the button is the last thing in sight, and the answer comes below it.
            frames.reveal(admin, "team-message")
        #endif
        frames.shoot(admin, 66, "team-admin-refused", waitingFor: "team-message")
        admin.terminate()

        let empty = openTeam(frames, extra: ["-AUNFixtureTeam", "empty"])
        frames.shoot(empty, 67, "team-empty", waitingFor: "team-empty")
        empty.terminate()

        let failed = openTeam(frames, extra: ["-AUNFixtureTeam", "failing"])
        frames.shoot(failed, 68, "team-failed", waitingFor: "team-load-error")
        failed.terminate()
    }

    @MainActor
    private func invitationFrames(_ frames: TeamFrames) {
        let invited = start(frames, extra: ["-AUNFixtureInvitations", "YES", "-AUNOpenTeamSheet", "invitations"])
        frames.shoot(invited, 69, "invitations", waitingFor: "invitation-accept-fixture-invitation-1")
        frames.press(invited, "invitation-accept-fixture-invitation-1")
        frames.shoot(invited, 70, "invitations-accepted", waitingFor: "invitations-open")
        invited.terminate()

        let leaving = start(frames, extra: ["-AUNFixtureChannelRole", "editor", "-AUNOpenTeamSheet", "leave"])
        frames.shoot(leaving, 71, "team-leave", waitingFor: "confirm-action")
        leaving.terminate()

        let menu = start(frames, extra: ["-AUNFixtureInvitations", "YES", "-AUNFixtureChannelRole", "admin"])
        frames.openMenu(menu)
        StoreScreenshot.capture(
            menu, self, .init(language: frames.language, theme: frames.theme, index: 72, name: "team-menu"), windowWithMenu: true)
        menu.terminate()
    }

    @MainActor
    private func start(_ frames: TeamFrames, height: CGFloat = 760, extra: [String] = []) -> XCUIApplication {
        #if os(macOS)
            return launch(frames.language, frames.theme, height: height, extra: extra)
        #else
            return launch(frames.language, frames.theme, scrollTo: nil, extra: extra)
        #endif
    }

    @MainActor
    private func openTeam(_ frames: TeamFrames, height: CGFloat = 760, extra: [String] = []) -> XCUIApplication {
        #if os(macOS)
            let app = start(frames, height: height, extra: extra)
            let section = app.descendants(matching: .any)["section-permissions"].firstMatch
            XCTAssertTrue(section.waitForExistence(timeout: 20))
            section.click()
        #else
            let app = start(frames, extra: extra + ["-AUNOpenTeamSheet", "permissions"])
        #endif
        XCTAssertTrue(app.descendants(matching: .any)["team-tabs"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        return app
    }
}

/// The steps between the frames, the same on a touch screen and the Mac.
@MainActor
private struct TeamFrames {
    let test: XCTestCase
    let language: String
    let theme: String

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func shoot(_ app: XCUIApplication, _ index: Int, _ name: String, waitingFor identifier: String, movesPage: Bool = true) {
        XCTAssertTrue(element(app, identifier).waitForExistence(timeout: 20), "\(identifier)\n\(app.debugDescription)")
        StoreScreenshot.capture(
            app, test, .init(language: language, theme: theme, index: index, name: name), edgeAttempts: 6,
            adjustEdges: movesPage ? ViewerWatchChannelFrames.fit(app) : nil)
    }

    func press(_ app: XCUIApplication, _ identifier: String) {
        let target = element(app, identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 20), "\(identifier)\n\(app.debugDescription)")
        press(target)
    }

    private func press(_ target: XCUIElement) {
        #if os(macOS)
            target.click()
        #else
            target.tap()
        #endif
    }

    /// Scrolls the page down until the control can be pressed.
    func reveal(_ app: XCUIApplication, _ identifier: String) {
        let target = element(app, identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 20), "\(identifier)\n\(app.debugDescription)")
        for _ in 0..<8 where !target.isHittable {
            #if os(macOS)
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
                    .scroll(byDeltaX: 0, deltaY: -260)
            #else
                app.swipeUp(velocity: .slow)
            #endif
        }
        XCTAssertTrue(target.isHittable, identifier)
    }

    func type(_ app: XCUIApplication, _ text: String) {
        let field = app.textFields["team-invitee"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        press(field)
        field.typeText(text)
    }

    #if os(iOS)
        /// What helps with typing is no help behind the keyboard.
        func checkAboveKeyboard(_ app: XCUIApplication, _ identifier: String) {
            let target = element(app, identifier)
            XCTAssertTrue(target.waitForExistence(timeout: 20), identifier)
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
            let above = NSPredicate { _, _ in target.frame.maxY <= keyboard.frame.minY }
            let settled = XCTNSPredicateExpectation(predicate: above, object: nil)
            XCTAssertEqual(
                XCTWaiter.wait(for: [settled], timeout: 10), .completed, "\(target.frame) is behind \(keyboard.frame)")
        }
    #endif

    /// The Activity half of the page's switch: its label is the page's own word for it.
    func openActivity(_ app: XCUIApplication) {
        let label = language == "ar" ? "النشاط" : "Activity"
        let tabs = element(app, "team-tabs")
        XCTAssertTrue(tabs.waitForExistence(timeout: 20))
        let named = tabs.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        if named.waitForExistence(timeout: 5) {
            #if os(macOS)
                // XCTest finds no hit point on a segment, so the mouse goes to its middle.
                named.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            #else
                press(named)
            #endif
        } else {
            press(tabs.descendants(matching: .any).element(boundBy: 1))
        }
    }

    func openMenu(_ app: XCUIApplication) {
        let button = element(app, "account-button")
        let loaded = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "Al Ummah Now", "الأمة الآن")
        let ready = XCTNSPredicateExpectation(predicate: loaded, object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed)
        press(button)
        #if os(iOS)
            XCTAssertTrue(app.permissionsMenuItem.waitForExistence(timeout: 10), app.debugDescription)
        #endif
    }
}
