#if os(iOS)
    import XCTest

    /// A sheet ends with its one action: nothing stands below it, and the keyboard and large text leave it in reach.
    @MainActor
    enum SheetEnd {
        /// The bar ends the sheet, with both of its buttons in reach.
        /// `first` stands on the page: the page the sheet covers stays in the tree, so the sheet is found by it.
        static func check(
            _ app: XCUIApplication, _ action: String, after cancel: String, on first: String, _ sheet: String
        ) {
            reachable(app, action, after: cancel, sheet)
            let save = app.buttons[action]
            // The page ends with the sheet, or where the bar begins.
            let holds = NSPredicate(format: "identifier == %@", first)
            let list = app.collectionViews.containing(holds).element(boundBy: 0)
            let page = list.exists ? list : app.scrollViews.containing(holds).element(boundBy: 0)
            XCTAssertTrue(page.exists, "\(sheet): no page with \(first)")
            XCTAssertLessThan(page.frame.maxY - save.frame.maxY, 60, "\(sheet): there is room for more below \(action)")
        }

        /// The same with the keyboard open: both buttons stand right above it, and `field` can be seen.
        static func checkAboveKeyboard(
            _ app: XCUIApplication, _ action: String, after cancel: String, field: XCUIElement, _ sheet: String
        ) {
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "\(sheet): no keyboard")
            reachable(app, action, after: cancel, sheet)
            let save = app.buttons[action]
            XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY + 1, "\(sheet): the keyboard covers \(action)")
            XCTAssertTrue(field.isHittable, "\(sheet): the field that is typed in stays on the screen")
            XCTAssertLessThanOrEqual(field.frame.minY, save.frame.minY, "\(sheet): \(action) comes after the field")
        }

        private static func reachable(_ app: XCUIApplication, _ action: String, after cancel: String, _ sheet: String) {
            let save = app.buttons[action]
            XCTAssertTrue(save.waitForExistence(timeout: 15), "\(sheet): no \(action)")
            XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(sheet): \(action) is out of reach")
            XCTAssertTrue(app.buttons[cancel].isHittable, "\(sheet): \(cancel) is out of reach")
        }

        /// A review frame, taken with `AUN_FRAME_THEMES` set.
        static func keep(_ test: XCTestCase, _ name: String) {
            guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else { return }
            Thread.sleep(forTimeInterval: 1.5)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
            shot.lifetime = .keepAlways
            test.add(shot)
        }
    }
#endif
