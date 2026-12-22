import XCTest

/// The first channel on iPhone, iPad and Mac. The error and the Dashboard both follow a real button press.
extension StoreScreenshots {
    @MainActor
    func testFirstChannelScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            let theme = "dark"
            func open(_ channels: String, invitation: Bool = false) -> XCUIApplication {
                var extra = ["-AUNFixtureChannels", channels, "-AUNFixtureNoNotifications", "YES"]
                if invitation { extra += ["-AUNFixtureAccountState", "invitation"] }
                #if os(macOS)
                    return launch(language, theme, height: 760, extra: extra)
                #else
                    return launch(language, theme, scrollTo: nil, extra: extra)
                #endif
            }
            func shoot(_ app: XCUIApplication, _ index: Int, _ name: String, waitingFor identifier: String) {
                let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
                XCTAssertTrue(element.waitForExistence(timeout: 20), identifier)
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: index, name: name))
            }
            func create(_ app: XCUIApplication) {
                let field = app.textFields["first-channel-name"].firstMatch
                XCTAssertTrue(field.waitForExistence(timeout: 20))
                let name = language == "ar" ? "قناة أمينة" : "Amina’s channel"
                let create = app.buttons["first-channel-create"].firstMatch
                #if os(macOS)
                    field.click()
                    field.typeText(name)
                    create.click()
                #else
                    field.tap()
                    field.typeText(name + "\n")
                    create.tap()
                #endif
            }

            let app = open("none")
            shoot(app, 40, "first-form", waitingFor: "first-channel-name")
            create(app)
            shoot(app, 41, "first-created", waitingFor: "dashboard-recent-empty")
            app.terminate()

            let conflict = open("nameTaken")
            create(conflict)
            shoot(conflict, 42, "first-error", waitingFor: "first-channel-error")
            conflict.terminate()

            let invitation = open("none", invitation: true)
            shoot(invitation, 43, "first-no-access", waitingFor: "first-channel-member")
            XCTAssertFalse(invitation.textFields["first-channel-name"].firstMatch.exists)
            invitation.terminate()
        }
    }
}
