#if os(iOS)
    import UIKit
    import XCTest

    /// Real sign-in against auth.qa through the system web authentication session, shared by the Studio and viewer
    /// live QA tests: the app's "sign-in" button opens Auth's form, the QA account's email and password go in, and the
    /// app comes back with its "account-button".
    ///
    /// Runs only when the runner has `AUN_LIVE_QA=1`, `AUN_QA_EMAIL` and `AUN_QA_PASSWORD` (pass them to xcodebuild
    /// with the `TEST_RUNNER_` prefix). CI runs it in the `live-qa` job; it never runs in the hermetic jobs.
    /// Every failure text is fixed and allow-listed in scripts/scan-live-qa.py, which redacts the rest.
    class LiveQATestCase: XCTestCase {
        /// The app's name in failure texts: "Studio" or "Viewer".
        var appName: String { "Studio" }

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
                case .browserClose: "The app opened without an account button after the browser closed."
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
        /// Sign-ins must fit the test's XCTest allowance (ci.sh live-qa passes it: 7 minutes, the viewer's 10); a second
        /// one needs this much left.
        private static let retryBudget: TimeInterval = 200
        private static let allowance: TimeInterval =
            ProcessInfo.processInfo.environment["AUN_QA_ALLOWANCE"].flatMap { TimeInterval($0) } ?? 420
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

        /// Launches the QA build signed in as the QA account (signing in through auth.qa when needed).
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

        /// One pass through the sheet: email, Continue, password by paste, submit, then the app's account button.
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
            // The sheet answered: what the page or the app shows now is an outcome, not an unresponsive sheet.
            let message =
                if passwordField.exists {
                    "The QA sign-in form was still open after submitting."
                } else if app.descendants(matching: .any)["notice"].firstMatch.exists {
                    "\(appName) showed a notice after the browser closed."
                } else if app.progressIndicators["sign-in-progress"].exists {
                    "\(appName) was still signing in after the browser closed."
                } else if app.buttons["sign-in"].exists {
                    "\(appName) returned to the sign-in screen after the browser closed."
                } else {
                    "\(appName) opened without an account button after the browser closed."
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
                appName + " " + state(app),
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

            // If the first paste is interrupted, retry the input only. The form has not been submitted. On a slow
            // simulator the long press, the edit menu and Paste took over 30 s (run 49910735178), so the item lives
            // for two minutes; the defer clears it either way.
            for _ in 0..<2 {
                pasteboard.setItems(
                    [["public.utf8-plain-text": password]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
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
    }
#endif
