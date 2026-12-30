import UIKit
import XCTest

/// Studio against QA, as the QA creator: the shared sign-in (UITests/Shared/LiveQASignIn.swift), what Studio showed when a
/// test failed, and signing every account out.
class StudioLiveQATestCase: LiveQATestCase {
    /// All Studio stages in one live pass share a title prefix. Standalone runs use the usual QA prefix.
    var marker: String {
        guard let batch = ProcessInfo.processInfo.environment["AUN_QA_UPLOAD_BATCH"], !batch.isEmpty else { return "E2E Native" }
        return "E2E Native " + batch
    }

    override func tearDown() async throws {
        if (testRun?.totalFailureCount ?? 0) > 0 {
            await MainActor.run {
                let app = XCUIApplication()
                guard app.state == .runningForeground else { return }
                if app.buttons["retry"].exists {
                    XCTContext.runActivity(named: "Studio shows Retry") { _ in }
                }
                if app.descendants(matching: .any)["no-channels"].firstMatch.exists {
                    XCTContext.runActivity(named: "Studio shows No channels") { _ in }
                }
                // Only these fixed tab names may leave the private result bundle.
                let labels = Set(app.tabBars.buttons.allElementsBoundByIndex.map(\.label))
                let titles = [
                    ("Dashboard", "لوحة التحكم"), ("Content", "المحتوى"), ("Upload", "رفع"),
                    ("Create", "إنشاء"),
                    ("Analytics", "التحليلات"), ("Editor", "المحرر"),
                ]
                let tabs = titles.filter { labels.contains($0.0) || labels.contains($0.1) }.map(\.0)
                let description = tabs.isEmpty ? "none recognized" : tabs.joined(separator: ", ")
                XCTContext.runActivity(named: "Studio tabs at failure: " + description) { _ in }
            }
        }
        try await super.tearDown()
    }

    @MainActor
    func signOutAll(_ app: XCUIApplication) {
        for _ in 0..<3 {
            guard app.buttons["account-button"].waitForExistence(timeout: 5) else { return }
            app.buttons["account-button"].tap()
            app.accountsMenuItem.tap()
            let signOut = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'account-sign-out-'")).firstMatch
            guard signOut.waitForExistence(timeout: 10) else { return }
            signOut.tap()
            app.buttons["confirm-action"].tap()
            if app.buttons["sign-in"].waitForExistence(timeout: 10) { return }
        }
    }
}

final class LiveQASignInTests: StudioLiveQATestCase {
    @MainActor
    func testSignInThroughAuth() throws {
        let app = try launchSignedIn()
        let identity = app.buttons["account-button"]
        XCTAssertTrue(identity.waitForExistence(timeout: 60))
        keep("signed-in")
        identity.tap()
        keep("identity-menu")
        app.tap()
    }
}

final class LiveQAUploadTests: StudioLiveQATestCase {
    /// The channel's real playlists load in the upload form, with no error, in both languages.
    @MainActor
    private func assertPlaylistsLoad(_ app: XCUIApplication, language: String) {
        let playlist = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'upload-playlist-'")).firstMatch
        var swipes = 0
        while !playlist.exists, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(playlist.waitForExistence(timeout: 20), "no playlist row")
        let error = language == "ar" ? "تعذّر" : "We couldn’t load"
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", error)).count, 0)
        keep("upload-playlists-\(language)")
    }

    /// Uploads one generated private clip through the real TUS proxy to the creator's channel.
    @MainActor
    func testUploadOnePrivateClip() throws {
        let app = try launchSignedIn(extra: ["-AUNSampleVideos", "1"])
        app.openUpload("en")
        let pattern = app.textFields["upload-pattern"]
        XCTAssertTrue(pattern.waitForExistence(timeout: 30))
        pattern.tap()
        pattern.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 3) { app.menuItems["Select All"].tap() }
        pattern.typeText("\(marker) upload {{date}} {{n}}\n")
        app.chooseUploadVisibility("Private")
        keep("upload-form-en")
        assertPlaylistsLoad(app, language: "en")
        let send = app.buttons["upload-send"]
        SheetEnd.bringClear(send, in: app, above: app.buttons["tab-create"].firstMatch)
        XCTAssertTrue(send.isEnabled, "The upload button was disabled.")
        send.tap()
        let states = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'upload-state-'"))
        // The row follows its video, so a short one may be processed by now.
        let done = states.matching(
            NSPredicate(
                format: "value CONTAINS %@ OR value CONTAINS %@", "Uploaded. We’re getting the video ready.",
                "Your video has finished processing."))
        // An upload that ended for a reason has a button to try again or to choose the video.
        let failed = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'upload-resume-' OR identifier BEGINSWITH 'upload-choose-'"))
        let deadline = Date().addingTimeInterval(240)
        while done.count < 1, failed.count < 1, Date() < deadline { sleep(2) }
        keep("upload-queue-en")
        // What the queue said when it did not finish: "0% uploaded" is a request that never got going
        let rows = states.allElementsBoundByIndex.map { $0.value as? String ?? "" }
        XCTAssertEqual(done.count, 1, "the upload did not finish; the queue says: \(rows)")
    }

    /// The Arabic form against QA: right to left, playlists loaded. Nothing is uploaded.
    @MainActor
    func testArabicFormLoadsPlaylists() throws {
        let app = try launchSignedIn(language: "ar", extra: ["-AUNSampleVideos", "1"])
        app.openUpload("ar")
        XCTAssertTrue(app.textFields["upload-pattern"].waitForExistence(timeout: 30))
        app.swipeUp()
        keep("upload-form-ar")
        assertPlaylistsLoad(app, language: "ar")
    }
}

/// Manage against QA on the creator's own test uploads ("E2E Native …"): find them, bulk edit, delete, then
/// queue them for permanent deletion, which also cleans up after the upload test. Then analytics.
final class LiveQAManageTests: StudioLiveQATestCase {
    @MainActor
    private func noLoadError(_ app: XCUIApplication) {
        XCTAssertEqual(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "We couldn’t load")).count, 0,
            "a load error is on screen")
    }

    @MainActor
    private func testRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'video-' AND label CONTAINS %@", marker))
    }

    /// Selects every matching row in a lazily virtualized SwiftUI `List`, even when rows are off-screen or a reload
    /// changes the visible cells mid-pass.
    @MainActor
    private func selectAllRows(matching query: XCUIElementQuery, in app: XCUIApplication, listIdentifier: String? = nil) {
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 20))
        var tapped: Set<String> = []
        var swipes = 0
        let deadline = Date().addingTimeInterval(60)
        while true {
            guard Date() < deadline else {
                XCTFail("Timed out selecting test uploads.")
                return
            }
            let remaining = query.matching(NSPredicate(format: "identifier != '' AND NOT (identifier IN %@)", Array(tapped)))
            let next = remaining.firstMatch
            if next.exists {
                let id = next.identifier
                let target = query.matching(identifier: id).firstMatch
                XCTAssertTrue(target.exists, "The matching upload row disappeared before selection.")
                target.tap()
                tapped.insert(id)
                continue
            }
            guard tapped.count >= 4, swipes < 6 else { break }
            let container =
                listIdentifier.map { app.descendants(matching: .any)[$0].firstMatch } ?? app.collectionViews.firstMatch
            guard container.exists else { break }
            container.swipeUp()
            swipes += 1
            if !remaining.firstMatch.exists { break }
        }
    }

    /// Opens the status tab that holds this test's uploads; false when none appears within about three minutes
    /// (a fresh upload takes a moment to reach the channel's content index).
    @MainActor
    private func openTabWithTestUploads(_ app: XCUIApplication) -> Bool {
        // All (the default on a current server) holds every status; an older server starts on Published, so each
        // status is tried through the Filters sheet too.
        let statuses = ["published", "processing", "drafts", "scheduled", "in_review", "not_approved", "failed"]
        let deadline = Date().addingTimeInterval(180)
        repeat {
            if testRows(app).firstMatch.waitForExistence(timeout: 6) { return true }
            noLoadError(app)
            for status in statuses {
                let filters = app.descendants(matching: .any).matching(identifier: "content-filters").firstMatch
                guard filters.waitForExistence(timeout: 10) else { break }
                filters.tap()
                let pill = app.descendants(matching: .any).matching(identifier: "sheet-status-\(status)").firstMatch
                let shown = pill.waitForExistence(timeout: 5)
                if shown { pill.tap() }
                app.buttons["sheet-done"].tap()
                guard shown else { continue }
                if testRows(app).firstMatch.waitForExistence(timeout: 6) { return true }
                noLoadError(app)
            }
        } while Date() < deadline
        return false
    }

    /// The bell's inbox lists the creator's real notifications: the seeded creator always has some, from uploads.
    /// (Runs before `testManage…`, which signs out at its end.)
    @MainActor
    func testInboxListsRealNotifications() throws {
        let app = try launchSignedIn()
        let bell = app.buttons["notifications-bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 60))
        bell.tap()
        let row = app.buttons.matching(
            NSPredicate(format: "identifier IN %@", ["notifications-mark-read", "notifications-mark-unread"])
        ).firstMatch
        let listed = row.waitForExistence(timeout: 60)
        noLoadError(app)
        XCTAssertTrue(listed, "The inbox listed no notification.")
        keep("inbox-live-en")
        app.buttons["notifications-done"].firstMatch.tap()
    }

    @MainActor
    func testManageTestUploadsAndAnalytics() throws {
        let app = try launchSignedIn()
        app.openStudioTab(named: "Content")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "content-filter-bar").firstMatch.waitForExistence(timeout: 30))
        noLoadError(app)
        keep("content-live-en")

        guard openTabWithTestUploads(app) else {
            // Right after the upload test (ci.sh live-qa) the uploads must be there; on their own, skip.
            if ProcessInfo.processInfo.environment["AUN_EXPECT_TEST_UPLOADS"] == "1" {
                XCTFail("The upload test's E2E Native videos never appeared in the channel's content.")
                return
            }
            throw XCTSkip("No \(marker) uploads on QA; run LiveQAUploadTests first.")
        }
        // Search narrows the tab to this test's uploads (and shows live suggestions).
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        field.tap()
        field.typeText(marker)
        let suggestion = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'suggestion-' AND label CONTAINS %@", marker))
        XCTAssertTrue(suggestion.firstMatch.waitForExistence(timeout: 20), "no live suggestion")
        keep("search-live-en")
        // Submitting closes the suggestions and shows the filtered list.
        app.keyboards.buttons["search"].firstMatch.tap()
        XCTAssertTrue(testRows(app).firstMatch.waitForExistence(timeout: 20))

        // Bulk edit: tag them.
        app.buttons["content-select"].tap()
        selectAllRows(matching: testRows(app), in: app, listIdentifier: "content-list")
        app.buttons["bulk-edit"].tap()
        let addTags = app.descendants(matching: .any)["bulk-add-tags"].firstMatch
        XCTAssertTrue(addTags.waitForExistence(timeout: 10))
        addTags.tap()
        addTags.typeText("e2e-native")
        keep("bulk-edit-live-en")
        app.buttons["bulk-apply"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "updated")).firstMatch
                .waitForExistence(timeout: 30))
        // Let the transient banner clear and the post-edit reload settle before tapping rows again.
        _ = app.descendants(matching: .any)["message"].firstMatch.waitForNonExistence(timeout: 8)

        // Soft delete.
        if !testRows(app).firstMatch.waitForExistence(timeout: 5) {
            // A clip that was still processing during bulk edit may have finished and moved to Published.
            XCTAssertTrue(openTabWithTestUploads(app), "The upload test's E2E Native videos disappeared after bulk edit.")
        }
        if !app.buttons["bulk-delete"].exists {
            if !app.buttons["Done"].exists { app.buttons["content-select"].tap() }
            selectAllRows(matching: testRows(app), in: app, listIdentifier: "content-list")
        }
        app.buttons["bulk-delete"].tap()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10))
        app.buttons["confirm-action"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Restore from Recently deleted"))
                .firstMatch.waitForExistence(timeout: 30))

        // Recently deleted: queue them for permanent deletion (cleanup).
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        app.chooseVideosStatus("deleted", label: "Recently deleted")
        let deleted = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'deleted-' AND label CONTAINS %@", marker))
        XCTAssertTrue(deleted.firstMatch.waitForExistence(timeout: 30))
        noLoadError(app)
        keep("recently-deleted-live-en")
        selectAllRows(matching: deleted, in: app)
        app.buttons["deleted-purge"].tap()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10))
        app.buttons["confirm-action"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "queued for permanent deletion"))
                .firstMatch.waitForExistence(timeout: 30))
        keep("purged-live-en")

        app.openStudioTab(named: "Analytics")
        XCTAssertTrue(app.descendants(matching: .any)["analytics-range"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Top videos"].waitForExistence(timeout: 30))
        noLoadError(app)
        keep("analytics-live-en")

        // Sign out after the upload and manage tests have used the same real QA session.
        signOutAll(app)
        XCTAssertTrue(app.buttons["sign-in"].waitForExistence(timeout: 30), "Studio did not return to sign-in after sign-out.")
    }
}
