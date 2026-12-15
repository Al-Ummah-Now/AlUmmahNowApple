import UIKit
import XCTest

/// Real sign-in against auth.qa through the system web authentication session.
///
/// Runs only when the runner has `AUN_LIVE_QA=1`, `AUN_QA_EMAIL` and `AUN_QA_PASSWORD` (pass them to xcodebuild
/// with the `TEST_RUNNER_` prefix). CI runs it in the `live-qa` job; it never runs in the hermetic jobs.
class LiveQATestCase: XCTestCase {
    /// The step of the system sign-in sheet that failed, in fixed words the redacted CI report keeps
    /// (scripts/scan-live-qa.py). The message is the test's own failure text for that step.
    enum SignInStep: String {
        case emailAppear = "email field appear"
        case emailTappable = "email field tappable"
        case emailFocus = "email field focus"
        case passwordAppear = "password field appear"
        case passwordTappable = "password field tappable"
        case passwordFocus = "password field focus"
        case paste = "password paste"
        case browserClose = "browser close"

        var message: String {
            switch self {
            case .emailAppear: "The QA sign-in email field did not appear."
            case .emailTappable: "The QA sign-in email field did not become tappable."
            case .emailFocus: "The QA sign-in email field did not receive focus."
            case .passwordAppear: "The QA sign-in password field did not appear."
            case .passwordTappable: "The QA sign-in password field did not become tappable."
            case .passwordFocus: "The QA sign-in password field did not receive focus."
            case .paste: "The QA sign-in password field was still empty after paste."
            case .browserClose: "Studio opened without an account button after the browser closed."
            }
        }
    }

    /// Why one sign-in through the sheet did not finish. `retry` is true only when the sheet stopped responding;
    /// a page or app outcome (the form still open after submitting, a notice, the sign-in screen) is never retried.
    private struct SignInFailure: Error {
        let step: SignInStep
        let message: String
        let retry: Bool
    }

    /// Set while a sign-in through the sheet runs. XCUITest reports an unresponsive sheet or app as an issue
    /// ("Failed to get matching snapshot", "Failed to tap", ...), which would stop the test at once; during a
    /// sign-in such an issue is held back and turns into a sheet failure that the sign-in retries once.
    private var inSignIn = false
    private var uiQueryFailed = false
    /// Sign-ins must fit the 7-minute XCTest allowance (ci.sh live-qa); a second one needs this much left.
    private static let retryBudget: TimeInterval = 200
    private static let allowance: TimeInterval = 420
    private static let unresponsive = "The QA sign-in sheet stopped responding."
    private var testStarted = Date()

    override func setUp() {
        continueAfterFailure = false
        testStarted = Date()
    }

    override func record(_ issue: XCTIssue) {
        if inSignIn, issue.compactDescription.hasPrefix("Failed to ") {
            uiQueryFailed = true
            return
        }
        super.record(issue)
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
                    ("Analytics", "التحليلات"), ("Editor", "المحرر"),
                ]
                let tabs = titles.filter { labels.contains($0.0) || labels.contains($0.1) }.map(\.0)
                let description = tabs.isEmpty ? "none recognized" : tabs.joined(separator: ", ")
                XCTContext.runActivity(named: "Studio tabs at failure: " + description) { _ in }
            }
        }
        try await super.tearDown()
    }

    /// Launches the QA build signed in as the QA creator (signing in through auth.qa when needed).
    @MainActor
    func launchSignedIn(language: String = "en", extra: [String] = []) throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        guard env["AUN_LIVE_QA"] == "1", let email = env["AUN_QA_EMAIL"], let password = env["AUN_QA_PASSWORD"] else {
            throw XCTSkip("Set AUN_LIVE_QA=1, AUN_QA_EMAIL and AUN_QA_PASSWORD to run against QA.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-AUNLanguage", language, "-ApplePersistenceIgnoreState", "YES"] + extra
        app.launch()
        if app.buttons["account-button"].waitForExistence(timeout: 10) { return app }
        try signIn(app, email: email, password: password)
        return app
    }

    /// Signs in through the real sheet. When the sheet stops responding, it is dismissed with the app and the whole
    /// sign-in runs once more; a second failure fails the test.
    @MainActor
    func signIn(_ app: XCUIApplication, email: String, password: String) throws {
        let signIn = app.buttons["sign-in"]
        let web = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        for attempt in 1...2 {
            XCTAssertTrue(signIn.waitForExistence(timeout: 30))
            let started = Date()
            inSignIn = true
            uiQueryFailed = false
            let failure: SignInFailure
            do {
                try signInOnce(app, web: web, email: email, password: password, signIn: signIn)
                inSignIn = false
                return
            } catch let error as SignInFailure {
                failure = error
            }
            if failure.retry {
                noteUnresponsiveSheet(failure.step, attempt: attempt, app: app, web: web, since: started)
            }
            inSignIn = false
            let left = Self.allowance - Date().timeIntervalSince(testStarted)
            guard attempt == 1, failure.retry, left >= Self.retryBudget else {
                let noTime = attempt == 1 && failure.retry
                XCTFail(noTime ? "The QA sign-in sheet stopped responding with no time left to retry." : failure.message)
                return
            }
            XCTContext.runActivity(named: "Sign-in sheet unresponsive, retrying (attempt 2/2)") { _ in }
            // Ending the app ends its web authentication session and the sheet with it.
            app.terminate()
            app.launch()
            if app.buttons["account-button"].waitForExistence(timeout: 10) { return }
        }
    }

    /// One pass through the sheet: email, Continue, password by paste, submit, then Studio's account button.
    @MainActor
    private func signInOnce(
        _ app: XCUIApplication, web: XCUIApplication, email: String, password: String, signIn: XCUIElement
    ) throws {
        // A step fails when its wait came back false or XCUITest could not read the sheet meanwhile.
        func require(_ ok: Bool, _ step: SignInStep) throws {
            if uiQueryFailed { throw SignInFailure(step: step, message: Self.unresponsive, retry: true) }
            if !ok { throw SignInFailure(step: step, message: step.message, retry: true) }
        }
        func requireResponsive(_ step: SignInStep) throws { try require(true, step) }
        signIn.tap()

        let emailField = web.textFields["Email"].firstMatch
        try require(emailField.waitForExistence(timeout: 30), .emailAppear)
        if !emailField.hasFocus {
            try require(emailField.wait(for: \.isHittable, toEqual: true, timeout: 10), .emailTappable)
            emailField.tap()
        }
        try require(emailField.wait(for: \.hasFocus, toEqual: true, timeout: 10), .emailFocus)
        let started = Date()
        // Return is the page's Continue: it looks the email up, then focuses the password itself. That focus comes
        // after a network round trip, and Safari can refuse it; a tap on the field is the fallback.
        emailField.typeText(email + "\n")
        let passwordField = web.secureTextFields["Password"].firstMatch
        try require(passwordField.waitForExistence(timeout: 10), .passwordAppear)
        var focused = passwordField.wait(for: \.hasFocus, toEqual: true, timeout: 10)
        for attempt in 1...2 where !focused {
            noteSignInState(after: attempt == 1 ? "Return" : "tap 1", app: app, web: web, since: started)
            scrollPasswordClearOfKeyboard(passwordField, in: web)
            try require(passwordField.wait(for: \.isHittable, toEqual: true, timeout: 10), .passwordTappable)
            passwordField.tap()
            focused = passwordField.wait(for: \.hasFocus, toEqual: true, timeout: 10)
        }
        if !focused { noteSignInState(after: "tap 2", app: app, web: web, since: started) }
        try require(focused, .passwordFocus)
        try require(pastePassword(password, into: passwordField, in: web), .paste)
        passwordField.typeText("\n")

        if app.buttons["account-button"].waitForExistence(timeout: 60) { return }
        try requireResponsive(.browserClose)
        // The sheet answered: what the page or Studio shows now is an outcome, not an unresponsive sheet.
        let message =
            if passwordField.exists {
                "The QA sign-in form was still open after submitting."
            } else if app.descendants(matching: .any)["notice"].firstMatch.exists {
                "Studio showed a notice after the browser closed."
            } else if app.progressIndicators["sign-in-progress"].exists {
                "Studio was still signing in after the browser closed."
            } else if app.buttons["sign-in"].exists {
                "Studio returned to the sign-in screen after the browser closed."
            } else {
                SignInStep.browserClose.message
            }
        try requireResponsive(.browserClose)
        throw SignInFailure(step: .browserClose, message: message, retry: false)
    }

    /// Names the step where the sheet stopped responding and summarizes the sheet's accessibility hierarchy in counts
    /// and fixed words only: the redacted CI report keeps this line (scripts/scan-live-qa.py), never a label, a value
    /// or a screenshot.
    @MainActor
    private func noteUnresponsiveSheet(
        _ step: SignInStep, attempt: Int, app: XCUIApplication, web: XCUIApplication, since start: Date
    ) {
        func state(_ app: XCUIApplication) -> String {
            switch app.state {
            case .runningForeground: "foreground"
            case .runningBackground: "background"
            case .runningBackgroundSuspended: "suspended"
            case .notRunning: "not running"
            default: "unknown"
            }
        }
        uiQueryFailed = false
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let keyboard = app.keyboards.firstMatch.exists || web.keyboards.firstMatch.exists
        let alert = springboard.alerts.firstMatch.exists
        let counts = [
            ("web views", web.webViews.count), ("text fields", web.textFields.count),
            ("secure text fields", web.secureTextFields.count), ("buttons", web.buttons.count),
        ]
        let hierarchy =
            uiQueryFailed
            ? "hierarchy unavailable"
            : counts.map { "\($0.0) \(min($0.1, 999))" }.joined(separator: ", ")
        let seconds = Date().timeIntervalSince(start)
        let parts = [
            "Safari " + state(web),
            "Studio " + state(app),
            "keyboard " + (keyboard ? "shown" : "hidden"),
            "alert " + (alert ? "shown" : "none"),
            hierarchy,
            "elapsed " + (seconds < 60 ? "under 1 min" : seconds < 180 ? "1-3 min" : "over 3 min"),
        ]
        let title = "Sign-in sheet unresponsive at \(step.rawValue) (attempt \(attempt)/2): "
        XCTContext.runActivity(named: title + parts.joined(separator: ", ")) { _ in }
    }

    /// Names what the sign-in sheet showed when the password field had no focus, in fixed words only: the redacted CI
    /// report keeps this line (scripts/scan-live-qa.py), never the page's text or the typed values.
    @MainActor
    private func noteSignInState(after step: String, app: XCUIApplication, web: XCUIApplication, since start: Date) {
        let safari =
            switch web.state {
            case .runningForeground: "foreground"
            case .runningBackground: "background"
            case .runningBackgroundSuspended: "suspended"
            case .notRunning: "not running"
            default: "unknown"
            }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let card = web.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A new version")).firstMatch
        let seconds = Date().timeIntervalSince(start)
        let parts = [
            "Safari " + safari,
            "keyboard " + (app.keyboards.firstMatch.exists || web.keyboards.firstMatch.exists ? "shown" : "hidden"),
            "alert " + (springboard.alerts.firstMatch.exists ? "shown" : "none"),
            "email " + (web.textFields["Email"].firstMatch.hasFocus ? "focused" : "not focused"),
            "options " + (web.buttons["Email me a sign-in link"].firstMatch.exists ? "shown" : "hidden"),
            "card " + (card.exists ? "shown" : "hidden"),
            "elapsed " + (seconds < 60 ? "under 1 min" : seconds < 180 ? "1-3 min" : "over 3 min"),
        ]
        XCTContext.runActivity(named: "Sign-in state after \(step): " + parts.joined(separator: ", ")) { _ in }
    }

    @MainActor
    private func scrollPasswordClearOfKeyboard(_ field: XCUIElement, in web: XCUIApplication) {
        // On iOS 27 the form navigation accessory can cover a focused field. Drag the form
        // above it without scrolling the field under the sheet's top toolbar.
        let keyboardDone = web.buttons["Done"].firstMatch
        if keyboardDone.exists && field.frame.maxY >= keyboardDone.frame.minY {
            let fieldTop = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            let start = fieldTop.withOffset(CGVector(dx: 0, dy: -60))
            let end = start.withOffset(CGVector(dx: 0, dy: -135))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
    }

    @MainActor
    private func pastePassword(_ password: String, into field: XCUIElement, in web: XCUIApplication) -> Bool {
        // Key synthesis records its input. Keep the password on the local pasteboard until Safari reads it.
        let emptyValue = field.value as? String
        let didPaste = NSPredicate { _, _ in
            guard let value = field.value as? String else { return false }
            return !value.isEmpty && value != emptyValue
        }
        let pasteboard = UIPasteboard.general
        defer { pasteboard.items = [] }

        // If the first paste is interrupted, retry the input only. The form has not been submitted.
        for _ in 0..<2 {
            pasteboard.setItems(
                [["public.utf8-plain-text": password]],
                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(30)]
            )
            scrollPasswordClearOfKeyboard(field, in: web)
            field.press(forDuration: 0.65)
            let paste = web.menuItems["Paste"].firstMatch
            if paste.waitForExistence(timeout: 5) && paste.isHittable {
                paste.tap()
            } else {
                field.typeKey("v", modifierFlags: .command)
            }
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allowPaste = springboard.alerts.buttons["Allow Paste"].firstMatch
            if allowPaste.exists && allowPaste.isHittable { allowPaste.tap() }
            let filled = XCTNSPredicateExpectation(predicate: didPaste, object: nil)
            if XCTWaiter.wait(for: [filled], timeout: 5) == .completed { return true }
        }
        return false
    }

    @MainActor
    func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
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

final class LiveQASignInTests: LiveQATestCase {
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

final class LiveQAUploadTests: LiveQATestCase {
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
        app.openStudioTab(named: "Upload")
        let pattern = app.textFields["upload-pattern"]
        XCTAssertTrue(pattern.waitForExistence(timeout: 30))
        pattern.tap()
        pattern.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 3) { app.menuItems["Select All"].tap() }
        pattern.typeText("E2E Native upload {{date}} {{n}}\n")
        app.swipeUp()
        keep("upload-form-en")
        app.segmentedControls["upload-visibility"].buttons["Private"].tap()
        assertPlaylistsLoad(app, language: "en")
        let send = app.buttons["upload-send"]
        for _ in 0..<8 {
            if send.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(send.isHittable, "The upload button stayed out of reach after scrolling.")
        XCTAssertTrue(send.isEnabled, "The upload button was disabled.")
        send.tap()
        let done = app.staticTexts.matching(
            NSPredicate(format: "label == %@", "Uploaded. Processing starts on the server."))
        let failed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "upload stopped"))
        let deadline = Date().addingTimeInterval(240)
        while done.count < 1, failed.count < 1, Date() < deadline { sleep(2) }
        keep("upload-queue-en")
        // What the queue said when it did not finish: "Uploading, 0%" is a request that never got going
        let rows = app.staticTexts.allElementsBoundByIndex.map(\.label).filter {
            $0.contains("%") || $0.localizedCaseInsensitiveContains("upload")
        }
        XCTAssertEqual(done.count, 1, "the upload did not finish; the queue says: \(rows)")
    }

    /// The Arabic form against QA: right to left, playlists loaded. Nothing is uploaded.
    @MainActor
    func testArabicFormLoadsPlaylists() throws {
        let app = try launchSignedIn(language: "ar", extra: ["-AUNSampleVideos", "1"])
        app.openStudioTab(named: "رفع")
        XCTAssertTrue(app.textFields["upload-pattern"].waitForExistence(timeout: 30))
        app.swipeUp()
        keep("upload-form-ar")
        assertPlaylistsLoad(app, language: "ar")
    }
}

/// Manage against QA on the creator's own test uploads ("E2E Native …"): find them, bulk edit, delete, then
/// queue them for permanent deletion, which also cleans up after the upload test. Then analytics.
final class LiveQAManageTests: LiveQATestCase {
    private let marker = "E2E Native"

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
            let candidates = query.allElementsBoundByIndex
            if let next = candidates.first(where: { !$0.identifier.isEmpty && !tapped.contains($0.identifier) }) {
                let id = next.identifier
                let target = query.matching(identifier: id).firstMatch
                if target.exists {
                    target.tap()
                    tapped.insert(id)
                }
                continue
            }
            guard tapped.count >= 4, swipes < 6 else { break }
            let container =
                listIdentifier.map { app.descendants(matching: .any)[$0].firstMatch } ?? app.collectionViews.firstMatch
            guard container.exists else { break }
            container.swipeUp()
            swipes += 1
            let hasMore = query.allElementsBoundByIndex.contains {
                !$0.identifier.isEmpty && !tapped.contains($0.identifier)
            }
            if !hasMore { break }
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
                XCTFail("The upload test's \(marker) videos never appeared in the channel's content.")
                return
            }
            throw XCTSkip("No \(marker) uploads on QA; run LiveQAUploadTests first.")
        }
        // Search narrows the tab to this test's uploads (and shows live suggestions).
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.swipeDown() }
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
        let addTags = app.textFields["bulk-add-tags"]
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
            XCTAssertTrue(openTabWithTestUploads(app), "The upload test's \(marker) videos disappeared after bulk edit.")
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
