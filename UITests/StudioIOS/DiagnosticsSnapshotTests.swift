import XCTest

final class DiagnosticsSnapshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testEnglishLight() throws { try capture("en", "light") }

    @MainActor
    func testEnglishDark() throws { try capture("en", "dark") }

    @MainActor
    func testArabicLight() throws { try capture("ar", "light") }

    @MainActor
    func testArabicDark() throws { try capture("ar", "dark") }

    @MainActor
    func testEnglishDarkEnabled() throws { try capture("en", "dark", enabled: true) }

    @MainActor
    func testArabicDarkEnabled() throws { try capture("ar", "dark", enabled: true) }

    @MainActor
    private func capture(_ language: String, _ theme: String, enabled: Bool = false) throws {
        let configuration = DiagnosticsSnapshot.Configuration(language: language, theme: theme, enabled: enabled)
        let app = try DiagnosticsSnapshot.launch(configuration)
        let menu = app.descendants(matching: .any).matching(identifier: "account-button").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        let accounts = app.accountsMenuItem
        XCTAssertTrue(accounts.waitForExistence(timeout: 10))
        accounts.tap()

        let diagnostics = DiagnosticsSnapshot.control(app, identifier: "accounts-diagnostics")
        let form = app.collectionViews.firstMatch
        // The switch can be in reach while its description is still below the screen: the picture is of the whole card.
        let card = app.descendants(matching: .any)["accounts-diagnostics-section"].firstMatch
        func wholeCardShows() -> Bool {
            guard diagnostics.exists, diagnostics.isHittable, card.exists else { return false }
            let top = app.navigationBars.firstMatch.frame.maxY
            let bottom = app.windows.firstMatch.frame.maxY - 40  // clear of the home indicator
            return card.frame.minY >= top && card.frame.maxY <= bottom
        }
        for _ in 0..<3 where !wholeCardShows() { form.swipeUp() }
        XCTAssertTrue(wholeCardShows(), "the Diagnostics card is not wholly on screen: \(card.frame)")
        // UIKit 27.2 changes the Accounts form's layout and switch rendering.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let variant = version.majorVersion == 27 && version.minorVersion >= 2 ? "-ios27-2" : ""
        try DiagnosticsSnapshot.capture(
            diagnostics, app: app, configuration: configuration, test: self, referenceVariant: variant)
    }
}
