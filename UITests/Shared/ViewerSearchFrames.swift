import XCTest

@MainActor
enum ViewerSearchFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        let app = StoreScreenshot.launch(language, theme, extra: ["-AUNReviewSearch", "YES", "-viewer.recentSearches", ""])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), app.debugDescription)
        func capture(_ index: Int, _ name: String) {
            StoreScreenshot.capture(app, test, .init(language: language, theme: theme, index: index, name: name))
        }
        capture(30, "search-empty")
        #if os(tvOS)
            XCUIRemote.shared.press(.select)
            let description = app.debugDescription
            if language == "en" { XCTAssertTrue(description.localizedCaseInsensitiveContains("dictate"), description) }
            let tree = XCTAttachment(string: description)
            tree.name = "tv-search-input-\(language)-\(theme)"
            tree.lifetime = .keepAlways
            test.add(tree)
        #elseif os(macOS)
            field.click()
        #else
            field.tap()
        #endif
        let query = language == "ar" ? "الكهف" : "Kahf"
        field.typeText(query)
        let resultTitle = language == "ar" ? "تلاوة سورة الكهف" : "Surat Al-Kahf recitation"
        XCTAssertTrue(app.buttons[resultTitle].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        capture(31, "search-suggestions")
        #if os(tvOS)
            let submit = app.cells.containing(.button, identifier: "viewer-submit-search").firstMatch
            for _ in 0..<4 where !submit.hasFocus { XCUIRemote.shared.press(.down) }
            XCTAssertTrue(submit.hasFocus, app.debugDescription)
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            field.typeKey(.return, modifierFlags: [])
        #else
            field.typeText("\n")
        #endif
        XCTAssertTrue(app.descendants(matching: .any)["viewer-search-results"].firstMatch.waitForExistence(timeout: 15))
        capture(32, "search-results")
        app.terminate()
    }
}
