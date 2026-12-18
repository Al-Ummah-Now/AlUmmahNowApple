import XCTest

@MainActor
enum ViewerNavigationFrames {
    static func open(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), app.debugDescription)
        #if os(tvOS)
            let cell = app.cells.containing(NSPredicate(format: "label == %@", element.label)).firstMatch
            func selected() -> Bool { element.hasFocus || (cell.exists && cell.hasFocus) }
            for _ in 0..<18 {
                if selected() { break }
                let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                let direction: XCUIRemote.Button = focused.exists && focused.frame.midY > element.frame.midY ? .up : .down
                XCUIRemote.shared.press(direction)
            }
            XCTAssertTrue(selected(), app.debugDescription)
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            element.click()
        #else
            element.tap()
        #endif
    }

    static func capture(
        _ app: XCUIApplication, _ test: XCTestCase, _ shot: StoreScreenshot.Shot
    ) {
        // Land review frames between rows after the tab bar finishes moving.
        #if os(tvOS)
            StoreScreenshot.capture(app, test, shot)
        #else
            StoreScreenshot.capture(app, test, shot) { attempt, edges in
                let distance = [44.0, 36.0, 54.0][attempt]
                let delta = edges.cuts.contains { $0.hasPrefix("top edge:") } ? distance : -distance
                #if os(macOS)
                    app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
                        .scroll(byDeltaX: 0, deltaY: delta)
                #else
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.65))
                    start.press(
                        forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)),
                        withVelocity: .slow, thenHoldForDuration: 0.15)
                #endif
            }
        #endif
    }

    static func record(_ test: XCTestCase, language: String, theme: String) {
        for (identifier, name, index) in [
            ("viewer-subscriptions", "subscriptions", 35), ("viewer-calendar", "calendar", 36),
            ("viewer-manage-playlists", "manage-playlists", 37),
        ] {
            var arguments = [
                "-AUNReviewDestination", "more", "-AUNFixtureSignedIn", "YES", "-AUNFixtureEvents", "YES",
            ]
            #if os(macOS)
                // Three poster rows fit without scrolling this capture away from the first thumbnail titles.
                if index == 35 { arguments += ["-AUNWindowHeight", "780"] }
            #endif
            let app = StoreScreenshot.launch(language, theme, extra: arguments)
            #if os(iOS)
                let row = app.buttons[identifier].firstMatch
            #else
                let row = app.descendants(matching: .any)[identifier].firstMatch
            #endif
            func capture(_ index: Int, _ name: String) {
                Self.capture(app, test, .init(language: language, theme: theme, index: index, name: name))
            }
            if index == 35 {
                Self.capture(app, test, .init(language: language, theme: theme, index: 34, name: "more"))
            }
            open(row, in: app)
            let loaded: XCUIElement
            switch index {
            case 35: loaded = app.descendants(matching: .any)["video-card-fixture-7"].firstMatch
            case 36: loaded = app.buttons["event-card-str_halqa_1"].firstMatch
            default: loaded = app.buttons["duplicates-watch-later"].firstMatch
            }
            XCTAssertTrue(loaded.waitForExistence(timeout: 30), app.debugDescription)
            capture(index, name)
            if index == 37 {
                open(loaded, in: app)
                XCTAssertTrue(
                    app.buttons[language == "ar" ? "إزالة التكرارات" : "Remove duplicates"].firstMatch
                        .waitForExistence(timeout: 30), app.debugDescription)
                capture(38, "remove-duplicates")
            }
            app.terminate()
        }
    }
}
