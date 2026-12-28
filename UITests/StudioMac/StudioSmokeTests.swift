import XCTest

/// Studio for Mac on fixtures: sign-in, channel picker and sign-out, in English and Arabic.
final class StudioSmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(
        _ language: String, signedIn: Bool = false, state: String = "creator", featuresOff: String = "", sampleVideos: Int = 0
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", signedIn ? "YES" : "NO", "-AUNLanguage", language,
            "-AUNFixtureAccountState", state, "-AUNFixtureFeaturesOff", featuresOff, "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launchArguments += ["-AUNSampleVideos", String(sampleVideos)]
        app.launch()
        return app
    }

    /// The identity menu: its value is "channel · role · account".
    @MainActor
    private func identity(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "account-button").firstMatch
    }

    /// The menu bar names the app as people know it ("Studio QA", the Debug build's QA name), never the target
    /// ("StudioMac"): Xcode's generated Info.plist forced CFBundleName to the target name (scripts/check_app_names.py).
    @MainActor
    func testAppMenuIsNamedForTheApp() {
        let app = launch("en")
        let appMenu = app.menuBars.menuBarItems["Studio QA"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 30), app.menuBars.firstMatch.debugDescription)
        XCTAssertFalse(app.menuBars.menuBarItems["StudioMac"].exists, "the app menu is named for the target")
    }

    @MainActor
    func testTagsLabelsInUploadAndEdit() {
        for (language, label) in [("en", "Tags"), ("ar", "الوسوم")] {
            let app = launch(language, signedIn: true, sampleVideos: 1)
            let upload = app.descendants(matching: .any)["section-upload"]
            XCTAssertTrue(upload.waitForExistence(timeout: 30))
            upload.click()
            assertTagsLabel(app, identifier: "upload-tags", label: label)

            app.descendants(matching: .any)["section-content"].click()
            let row = app.descendants(matching: .any).matching(identifier: "video-fixture-content-1").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            row.doubleClick()
            assertTagsLabel(app, identifier: "edit-tags", label: label)
            app.terminate()
        }
    }

    /// A form's label stands before its field: at the right in Arabic.
    @MainActor
    func testFormLabelsStandBeforeTheirFields() {
        for (language, label, isArabic) in [("en", "Title pattern", false), ("ar", "نمط العنوان", true)] {
            let app = launch(language, signedIn: true, sampleVideos: 1)
            let upload = app.descendants(matching: .any)["section-upload"]
            XCTAssertTrue(upload.waitForExistence(timeout: 30))
            upload.click()
            let field = app.textFields["upload-pattern"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            let title = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", label, label)).firstMatch
            XCTAssertTrue(title.exists, app.debugDescription)
            let middle = app.windows.firstMatch.frame.midX
            XCTAssertEqual(title.frame.midX > middle, isArabic, "\(language): \(title.frame) in \(app.windows.firstMatch.frame)")
            app.terminate()
        }
    }

    @MainActor
    private func assertTagsLabel(_ app: XCUIApplication, identifier: String, label: String) {
        let field = app.textFields[identifier]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        XCTAssertEqual(field.label, label)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch.exists)
    }

    @MainActor
    func testEnglishSignIn() {
        let app = launch("en")
        let signIn = app.buttons["sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.click()
        XCTAssertTrue(identity(app).waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["section-home"].exists)
    }

    @MainActor
    func testArabicSignedIn() {
        let app = launch("ar", signedIn: true)
        let card = identity(app)
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        // The Arabic section name, wherever the window shows it (sidebar row or header title).
        let dashboard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR value == %@", "لوحة التحكم", "لوحة التحكم")).firstMatch
        XCTAssertTrue(dashboard.waitForExistence(timeout: 10))
    }

    /// Off, unconfigured or not-in-tier features have no section (owner rule 2026-11-16).
    @MainActor
    func testUploadSectionFollowsTheFeature() {
        let on = launch("en", signedIn: true)
        XCTAssertTrue(on.descendants(matching: .any)["section-upload"].waitForExistence(timeout: 30))
        on.terminate()
        let off = launch("ar", signedIn: true, state: "invitation")
        XCTAssertTrue(off.descendants(matching: .any)["section-content"].waitForExistence(timeout: 30))
        XCTAssertFalse(off.descendants(matching: .any)["section-upload"].exists)
        off.terminate()
        let switchedOff = launch("en", signedIn: true, featuresOff: "upload")
        XCTAssertTrue(switchedOff.descendants(matching: .any)["section-content"].waitForExistence(timeout: 30))
        XCTAssertFalse(switchedOff.descendants(matching: .any)["section-upload"].exists)
    }

    /// Analytics answering 404 `feature_off` takes its section away without a message, before anyone opens it.
    @MainActor
    func testAnalyticsOffHidesItsSection() {
        let app = launch("en", signedIn: true, featuresOff: "analytics")
        XCTAssertTrue(app.descendants(matching: .any)["section-home"].waitForExistence(timeout: 30))
        let analytics = app.descendants(matching: .any)["section-analytics"]
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: analytics)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(app.descendants(matching: .any)["section-content"].exists)
        // No hollow Dashboard: its sections stay without Analytics.
        for section in ["dashboard-recent", "dashboard-held", "dashboard-queue"] {
            XCTAssertTrue(app.descendants(matching: .any)[section].waitForExistence(timeout: 15), section)
        }
    }

    @MainActor
    func testSignOutAsksFirst() {
        let app = launch("en", signedIn: true)
        let account = identity(app)
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.click()
        // On macOS 27 the open identity menu is not in the app's accessibility tree, so its items can't be queried.
        // Accounts is the menu's last item: Up arrow highlights it, Return picks it.
        let manage = app.descendants(matching: .any)["accounts-manage"].firstMatch
        if manage.waitForExistence(timeout: 2) {
            manage.click()
        } else {
            app.typeKey(.upArrow, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
        }
        let signOut = app.buttons["account-sign-out-fixture-creator"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 10))
        signOut.click()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10))
        app.buttons["confirm-action"].click()
        XCTAssertTrue(app.buttons["sign-in"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testContentAndRecentlyDeleted() {
        let app = launch("en", signedIn: true)
        let content = app.descendants(matching: .any)["section-content"]
        XCTAssertTrue(content.waitForExistence(timeout: 30))
        content.click()
        let row = app.descendants(matching: .any).matching(identifier: "video-fixture-content-1").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.click()
        XCTAssertTrue(app.descendants(matching: .any)["bulk-bar"].waitForExistence(timeout: 10))
        app.buttons["bulk-delete"].click()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10))
        app.buttons["confirm-action"].click()
        app.descendants(matching: .any)["section-deleted"].click()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "deleted-fixture-content-1").firstMatch
                .waitForExistence(timeout: 20))
    }

    @MainActor
    func testDeleteAccountRequiresTypedConfirmation() {
        let app = launch("en", signedIn: true)
        let account = identity(app)
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.click()
        let manage = app.descendants(matching: .any)["accounts-manage"].firstMatch
        if manage.waitForExistence(timeout: 2) {
            manage.click()
        } else {
            app.typeKey(.upArrow, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
        }
        let deleteButton = app.buttons["account-delete"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 10))
        deleteButton.click()
        let cancel = app.buttons["delete-account-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        let confirm = app.buttons["delete-account-confirm"]
        XCTAssertTrue(confirm.exists)
        XCTAssertFalse(confirm.isEnabled)
        // Escape is a way out; what was typed is not kept.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        deleteButton.click()
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertFalse(confirm.isEnabled)
        let input = app.textFields["delete-account-confirm-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.click()
        input.typeText("DELETE")
        XCTAssertTrue(confirm.isEnabled)
        confirm.click()
        XCTAssertTrue(app.buttons["sign-in"].waitForExistence(timeout: 20))
    }
}
