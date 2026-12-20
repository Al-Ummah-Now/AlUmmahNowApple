#if os(macOS)
    import XCTest

    /// A mouse click lands on the control drawn under the pointer, at the top of a scrolled page and after scrolling,
    /// in English and Arabic, with scroll bars always shown (the person's setting, or a mouse connected). Each Mac app
    /// shows the check row (`-AUNClickCheck`) on one of its scrolled pages: Studio's brand kit, the viewer's Home and
    /// the open review in Admin.
    final class ClickCheckTests: XCTestCase {
        @MainActor
        func testClicksLandOnTheDrawnControlInBothDirections() {
            continueAfterFailure = true
            for language in ["en", "ar"] {
                let app = XCUIApplication()
                app.launchArguments = [
                    "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNFixtureRole", "reviewer",
                    "-AUNLanguage", language, "-AUNTheme", "dark", "-AUNStudioSection", "brand",
                    "-ApplePersistenceIgnoreState", "YES", "-AppleShowScrollBars", "Always", "-AUNClickCheck", "YES",
                ]
                app.launch()
                let report = app.descendants(matching: .any).matching(identifier: "click-check-report").firstMatch
                if !report.waitForExistence(timeout: 30) {
                    // Admin opens on its queue: the check row is on an open review.
                    let review = app.descendants(matching: .any).matching(identifier: "queue-row-fx-risk").firstMatch
                    if review.waitForExistence(timeout: 30) { review.click() }
                }
                XCTAssertTrue(report.waitForExistence(timeout: 30), "no check row in \(language)")
                Thread.sleep(forTimeInterval: 1)
                let window = app.windows.firstMatch
                for step in ["top", "scrolled once", "scrolled twice"] {
                    if step != "top" {
                        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -60)
                        Thread.sleep(forTimeInterval: 1.5)
                    }
                    check(app, report, "\(language), \(step)")
                }
                app.terminate()
            }
        }

        @MainActor
        private func check(_ app: XCUIApplication, _ report: XCUIElement, _ context: String) {
            let window = app.windows.firstMatch
            let frame = window.frame
            let drawn = frames(text(report))
            XCTAssertEqual(drawn.count, 12, "\(context): \(text(report))")
            for name in drawn.keys.sorted() {
                guard let rect = drawn[name] else { continue }
                // AppKit's window points count from the bottom; XCUITest's from the top of the window.
                let center = CGVector(dx: rect.midX, dy: frame.height - rect.midY)
                let reported = app.descendants(matching: .any).matching(identifier: "click-check-\(name)").firstMatch.frame
                XCTAssertEqual(reported.midX - frame.minX, center.dx, accuracy: 1.5, "\(context): \(name) is reported elsewhere")
                let before = value(text(report), "count")
                window.coordinate(withNormalizedOffset: .zero).withOffset(center).click()
                let landed = eventually { self.value(self.text(report), "count") != before }
                let hit = landed ? value(text(report), "last") : "nothing"
                XCTAssertEqual(hit, name, "\(context): a click on \(name) reached \(hit)")
            }
        }

        @MainActor private func text(_ element: XCUIElement) -> String { (element.value as? String) ?? element.label }

        private func eventually(_ condition: @escaping () -> Bool) -> Bool {
            for _ in 0..<10 {
                if condition() { return true }
                Thread.sleep(forTimeInterval: 0.25)
            }
            return condition()
        }

        private func value(_ text: String, _ key: String) -> String {
            text.split(separator: " ").first { $0.hasPrefix("\(key)=") }.map { String($0.dropFirst(key.count + 1)) } ?? ""
        }

        private func frames(_ text: String) -> [String: CGRect] {
            var out: [String: CGRect] = [:]
            for part in text.split(separator: " ") {
                let pair = part.split(separator: "=")
                let numbers = pair.last?.split(separator: ",").compactMap { Double($0) } ?? []
                if pair.count == 2, numbers.count == 4 {
                    out[String(pair[0])] = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
                }
            }
            return out
        }
    }
#endif
