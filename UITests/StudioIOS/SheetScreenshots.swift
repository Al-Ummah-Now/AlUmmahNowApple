import XCTest

/// Two pages shown in a sheet: the bulk edit, whose title must read without the green header behind it, and the delete
/// confirmation, whose box is as tall as its words.
extension StoreScreenshots {
    @MainActor
    func testSheetFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = launch(language, theme, scrollTo: nil)
                func part(_ id: String) -> XCUIElement {
                    app.descendants(matching: .any).matching(identifier: id).firstMatch
                }
                func shoot(_ index: Int, _ name: String, waitingFor id: String) {
                    XCTAssertTrue(part(id).waitForExistence(timeout: 20), id)
                    StoreScreenshot.capture(
                        app, self, .init(language: language, theme: theme, index: index, name: name))
                }
                open(app, tab: language == "ar" ? "المحتوى" : "Content")
                XCTAssertTrue(part("video-fixture-content-1").waitForExistence(timeout: 20))
                app.buttons["content-select"].firstMatch.tap()
                part("video-fixture-content-1").tap()

                app.buttons["bulk-delete"].firstMatch.tap()
                shoot(73, "delete-confirm", waitingFor: "confirm-cancel")
                app.buttons["confirm-cancel"].firstMatch.tap()
                XCTAssertTrue(part("confirm-cancel").waitForNonExistence(timeout: 10))

                app.buttons["bulk-edit"].firstMatch.tap()
                shoot(74, "bulk-edit", waitingFor: "bulk-visibility")
                app.terminate()
            }
        }
    }
}
