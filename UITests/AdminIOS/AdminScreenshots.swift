import XCTest

/// Review pictures of every page of the Admin app on iPhone, iPad and Mac, on made-up content (`-AUNFixtureBoard`,
/// scripts/screenshots.sh admin-iphone, admin-ipad, admin-mac); skipped in normal test runs.
final class AdminScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "review pictures run from scripts/screenshots.sh")
        // One page that does not open must not cost the others their pictures.
        continueAfterFailure = true
    }

    /// An app that does not close can end a test early, and that is an expected failure: without this the pictures after it
    /// would be missing from a run that passed.
    private var missing: Set<String> = []

    override func tearDown() {
        XCTAssertTrue(missing.isEmpty, "no picture of \(missing.sorted().joined(separator: ", "))")
        super.tearDown()
    }

    private struct Page {
        /// The file's name, in the order to look at them.
        var name: String
        /// `-AUNAdminPage`.
        var path: String
        /// The page's identifier; nil waits for its section only.
        var identifier: String
        var board = "usual"
        var role = "admin"
        /// `-AUNFixtureBoardFailure`: the figures cannot be read.
        var failure = ""
        /// A second picture further down.
        var scrolls = false
        /// How far down its end is.
        var screens = 1
        /// What to tap before the picture is taken.
        var taps: [String] = []
        /// What the last tap opens.
        var opens = ""
    }

    private let looking: [Page] = [
        Page(name: "01-overview", path: "overview", identifier: "page-overview", scrolls: true),
        Page(name: "02-overview-trouble", path: "overview", identifier: "page-overview", board: "trouble"),
        Page(name: "03-overview-quiet", path: "overview", identifier: "page-overview", board: "quiet"),
        Page(name: "04-site", path: "site", identifier: "page-site", board: "trouble", scrolls: true),
        Page(name: "05-live", path: "live", identifier: "page-live"),
        Page(name: "06-overview-offline", path: "overview", identifier: "page-overview", failure: "offline"),
        Page(name: "07-figures-failed", path: "users", identifier: "page-figures", failure: "server"),
        Page(name: "08-site-no-permission", path: "site", identifier: "page-site", failure: "forbidden"),
        // The live app's queue, which has no header behind its bar: the title lies on the page (#277).
        Page(name: "09-review-queue", path: "", identifier: "queue-tabs", board: ""),
        Page(
            name: "09b-review-lists", path: "", identifier: "queue-tabs", board: "", taps: ["queue-more-lists"],
            opens: "queue-list-passed"),
        Page(
            name: "09c-review-recorded", path: "", identifier: "queue-tabs", board: "",
            taps: ["queue-more-lists", "queue-list-shadow"], opens: "queue-row-fx-recorded"),
    ]
    private let deciding: [Page] = [
        Page(name: "10-decisions", path: "decisions", identifier: "page-decisions"),
        Page(name: "11-decision-report", path: "decision/reports-comment-1", identifier: "page-decision"),
        Page(name: "12-decision-kids", path: "decision/kids-1", identifier: "page-decision"),
        Page(
            name: "16-decision-kids-player", path: "decision/kids-1", identifier: "page-decision",
            taps: ["decision-video"], opens: "decision-player"),
        Page(name: "17-decision-kids-held", path: "decision/kids-held", identifier: "page-decision"),
        Page(name: "18-review-video", path: "decision/videos-fx-risk", identifier: "approve", scrolls: true),
        Page(name: "19-review-audio", path: "decision/videos-fx-audio", identifier: "approve", scrolls: true),
        Page(name: "26-review-flags", path: "decision/videos-fx-risk", identifier: "approve", scrolls: true, screens: 2),
        Page(name: "27-decision-text", path: "decision/text-1", identifier: "page-decision"),
        Page(
            name: "28-review-recorded", path: "decision/videos-fx-recorded", identifier: "checked-by-itself", scrolls: true,
            screens: 2),
        Page(name: "34-review-passed", path: "decision/videos-fx-passed", identifier: "checked-by-itself", scrolls: true),
        Page(name: "35-reviews-recorded", path: "reviews/shadow", identifier: "queue-row-fx-recorded"),
        Page(name: "36-reviews-passed", path: "reviews/passed", identifier: "queue-row-fx-passed"),
        Page(name: "13-decision-request", path: "decision/access-1", identifier: "page-decision"),
        Page(name: "14-check-off", path: "decisions/videos", identifier: "page-decisions"),
        Page(name: "15-reviewer-only", path: "decisions", identifier: "page-decisions", role: "reviewer"),
        Page(name: "24-messages-unsent", path: "decisions/messages", identifier: "page-decisions", board: "trouble"),
        Page(name: "25-message-unsent", path: "decision/messages-1", identifier: "decision-unsent", board: "trouble"),
    ]
    /// On its own, for a run of only this page (the workflow's `test`: testMissed).
    private let missed: [Page] = [
        Page(
            name: "29-review-missed", path: "decision/videos-fx-recorded", identifier: "checked-by-itself", scrolls: true,
            taps: ["answers-missed"], opens: "missed-form")
    ]
    private let working: [Page] = [
        Page(name: "20-errors", path: "errors", identifier: "page-errors"),
        Page(name: "21-error", path: "cause/c-1", identifier: "page-cause", scrolls: true),
        Page(name: "22-jobs", path: "jobs", identifier: "page-errors", scrolls: true),
        Page(name: "23-job", path: "job/transcode:1", identifier: "page-job", scrolls: true),
        Page(name: "30-people", path: "people", identifier: "page-people"),
        Page(name: "31-person", path: "person/p-2", identifier: "page-person"),
        Page(name: "32-channels", path: "channels", identifier: "page-people"),
        Page(name: "33-channel", path: "channel/ch-1", identifier: "page-channel"),
    ]
    private let counting: [Page] = [
        Page(name: "40-costs", path: "costs", identifier: "page-figures", scrolls: true),
        Page(name: "41-visits", path: "visits", identifier: "page-figures", scrolls: true),
        Page(name: "42-views", path: "views", identifier: "page-figures"),
        Page(name: "43-users", path: "users", identifier: "page-figures"),
        Page(name: "44-playback", path: "playback", identifier: "page-figures"),
        Page(name: "45-content", path: "content", identifier: "page-figures"),
        Page(name: "46-newsletter", path: "newsletter", identifier: "page-figures"),
        Page(name: "50-settings", path: "settings", identifier: "page-settings", scrolls: true),
        Page(name: "51-checks", path: "checks", identifier: "page-checks"),
        Page(name: "52-alerts", path: "alerts", identifier: "page-alerts", scrolls: true, screens: 2),
        Page(name: "53-widgets", path: "widgets", identifier: "page-widgets", scrolls: true),
    ]

    @MainActor func testLooking() { shoot(looking) }
    @MainActor func testDeciding() { shoot(deciding) }
    @MainActor func testMissed() { shoot(missed) }
    @MainActor func testWorking() { shoot(working) }
    @MainActor func testCounting() { shoot(counting) }

    @MainActor
    private func shoot(_ pages: [Page]) {
        missing = Set(
            StoreScreenshot.languages.flatMap { language in
                StoreScreenshot.themes.flatMap { theme in
                    pages.flatMap { page in
                        (page.scrolls ? ["", "-more"] : [""]).map { "\(page.name)\($0)-\(theme)-\(language)" }
                    }
                }
            })
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                for page in pages {
                    let app = StoreScreenshot.launch(
                        language, theme,
                        extra: [
                            "-AUNFixtureSignedIn", "YES", "-AUNFixtureRole", page.role, "-AUNFixtureBoard", page.board,
                            "-AUNFixtureBoardFailure", page.failure,
                            "-AUNAdminPage", page.path, "-AUNFixtureCapturable", "YES", "-AUNWindowWidth", "1280",
                            "-AUNWindowHeight", "800",
                        ])
                    let opened = app.descendants(matching: .any).matching(identifier: page.identifier).firstMatch
                    XCTAssertTrue(opened.waitForExistence(timeout: 30), "\(page.name) did not open")
                    for name in page.taps {
                        let button = app.descendants(matching: .any).matching(identifier: name).firstMatch
                        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(page.name) has no \(name)")
                        #if os(macOS)
                            // A Mac app takes no notice of a tap, and a click does not bring its button into view.
                            for _ in 0..<12 where !button.isHittable { scrollDown(app) }
                            button.click()
                        #else
                            button.tap()
                        #endif
                    }
                    if !page.taps.isEmpty {
                        let shown = app.descendants(matching: .any).matching(identifier: page.opens).firstMatch
                        XCTAssertTrue(shown.waitForExistence(timeout: 20), "\(page.name) did not open \(page.opens)")
                        #if os(macOS)
                            if shown.frame.maxY > app.windows.firstMatch.frame.maxY { scrollDown(app) }
                        #endif
                    }
                    settle()
                    keep(app, "\(page.name)-\(theme)-\(language)")
                    if page.scrolls {
                        for _ in 0..<page.screens { scrollDown(app) }
                        keep(app, "\(page.name)-more-\(theme)-\(language)")
                    }
                    // The pictures are taken by now: a simulator that is slow to close the app must not cost them.
                    XCTExpectFailure("the simulator did not close the app in time", options: .nonStrict()) { app.terminate() }
                }
            }
        }
    }

    @MainActor
    private func scrollDown(_ app: XCUIApplication) {
        #if os(macOS)
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)).scroll(byDeltaX: 0, deltaY: -620)
        #else
            app.swipeUp()
        #endif
        settle()
    }

    private func settle() { _ = XCTWaiter().wait(for: [XCTestExpectation(description: "settle")], timeout: 1.5) }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
            let (device, screenshot) = ("mac", app.windows.firstMatch.screenshot())
        #else
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            let screenshot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "widgetframe__\(device)-app__\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        missing.remove(name)
    }
}
