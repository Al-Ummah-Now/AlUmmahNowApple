import XCTest

/// Going live on iPhone and iPad with a stand-in for the camera (`LiveCapture.fixture()`): nothing is sent.
extension XCUIApplication {
    static func liveTitle(_ language: String) -> String { language == "ar" ? "أذكار المساء" : "Evening adhkar" }

    @MainActor
    func live(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The Create tab, then the page behind one of its cards.
    @MainActor
    func openLive(_ language: String, card: String) {
        openStudioTab(named: language == "ar" ? "إنشاء" : "Create")
        let button = buttons[card].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "no card \(card)")
        button.tap()
    }

    /// Return closes the keyboard, so the button under the form is in reach.
    @MainActor
    func typeLiveTitle(_ language: String) {
        let title = textFields["live-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.tap()
        title.typeText(Self.liveTitle(language) + "\n")
    }

    @MainActor
    func tapLive(_ identifier: String) {
        let button = buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "no \(identifier)")
        for _ in 0..<4 where !button.isHittable { swipeUp() }
        button.tap()
    }

    /// From the form to on air.
    @MainActor
    func goLiveFromThisDevice(_ language: String) {
        openLive(language, card: "create-live")
        typeLiveTitle(language)
        tapLive("live-go")
        XCTAssertTrue(live("live-end").waitForExistence(timeout: 20), "never went on air")
    }

    /// How many are watching and the chat both come with the stream's next read.
    @MainActor
    func waitForLiveNumbersAndChat(_ language: String) {
        XCTAssertTrue(live("live-viewers").waitForExistence(timeout: 30), "no count of viewers")
        let words = language == "ar" ? "السلام عليكم" : "Assalamu alaikum"
        let message = descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 30), "no chat")
    }
}
