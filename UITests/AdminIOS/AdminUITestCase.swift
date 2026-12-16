import XCTest

/// The Admin app's UI tests: stop at the first failure, and quit the app after each test.
class AdminUITestCase: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Set while tearDown quits the app: a terminate that outlasts XCUITest's own 60 s limit is held back here, and the
    /// app's real exit (below) decides instead.
    /// Static so the main-actor block below needs no `self`; UI tests run one at a time.
    nonisolated(unsafe) private static var quitting = false

    override func record(_ issue: XCTIssue) {
        if Self.quitting, issue.compactDescription.hasPrefix("Failed to terminate") { return }
        super.record(issue)
    }

    /// Quit the app at the end of each test and wait until it is gone, so the next launch never has to terminate a
    /// busy instance (on a slow iPad simulator that terminate can time out and fail an unrelated test).
    ///
    /// Synchronous on purpose: a failure inside an async tearDown left the test runner in an endless wait, which hung
    /// the job until its time limit (CI run 49694830601). On the simulator, terminate once took longer than its 60 s
    /// limit after 14 quick ones (about 1 s each); the process then exited. Cleanup fails only when the app is still
    /// running after that.
    override func tearDown() {
        MainActor.assumeIsolated {
            let app = XCUIApplication()
            guard app.state != .notRunning else { return }
            AdminUITestCase.quitting = true
            app.terminate()
            AdminUITestCase.quitting = false
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 60), "The Admin app was still running after terminate.")
        }
        super.tearDown()
    }
}
