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
        for _ in 0..<3 where !(diagnostics.exists && diagnostics.isHittable) { form.swipeUp() }
        // UIKit 27.2 changes the Accounts form's layout and switch rendering.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let variant = version.majorVersion == 27 && version.minorVersion >= 2 ? "-ios27-2" : ""
        try DiagnosticsSnapshot.capture(
            diagnostics, app: app, configuration: configuration, test: self, referenceVariant: variant)
    }
}
