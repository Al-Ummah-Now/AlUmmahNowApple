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
        _ app: XCUIApplication, _ test: XCTestCase, _ shot: StoreScreenshot.Shot,
        distances: [Double] = [44, 36, 54, 30]
    ) {
        // Land review frames between rows after the tab bar finishes moving.
        #if os(tvOS)
            StoreScreenshot.capture(app, test, shot)
        #else
            StoreScreenshot.capture(app, test, shot, edgeAttempts: distances.count) { attempt, edges in
                let distance = distances[attempt]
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
                // Fit the subscribed channels and three poster rows in one frame.
                if index == 35 { arguments += ["-AUNWindowHeight", "850"] }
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
            case 35:
                XCTAssertTrue(app.buttons["subscribed-channel-fixture-channel"].firstMatch.waitForExistence(timeout: 30))
                loaded = app.buttons["video-card-fixture-7"].firstMatch
            case 36: loaded = app.buttons["event-card-str_halqa_1"].firstMatch
            default: loaded = app.buttons["duplicates-watch-later"].firstMatch
            }
            XCTAssertTrue(loaded.waitForExistence(timeout: 30), app.debugDescription)
            #if os(tvOS)
                if index == 35 { XCUIRemote.shared.press(.down) }
            #endif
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

    #if os(iOS) || os(macOS)
        /// A frame whose content is taller than the fixed drags of `capture` (a post, a row of Up next cards): each
        /// retry lifts the page so its cuts clear their edges (a cut at the top wholly above the top edge, one at the
        /// bottom wholly above the bottom edge with its gap). The lift is the smallest that also moves no other listed
        /// line onto an edge, so a lift that clears the bottom does not push the line above it through the top. Once the
        /// page stops moving at its end, it drops the page instead, by the smallest step that clears every line.
        static func captureLifting(_ app: XCUIApplication, _ test: XCTestCase, _ shot: StoreScreenshot.Shot) {
            #if os(macOS)
                let crop = true
                let shortest: CGFloat = 1
            #else
                let crop = false
                // A drag under about 12 points does not start the scroll view's pan.
                let shortest: CGFloat = 12
            #endif
            // What the last drag asked for and where the lines then stood: a drag moves the page less than asked (the
            // pan starts only after the finger has moved a little), and not at all once the page is at its end.
            var last: (request: CGFloat, places: [String: CGFloat])?
            var shortfall: CGFloat = 0
            var atEnd = false
            StoreScreenshot.capture(app, test, shot, edgeAttempts: 8) { _, edges in
                let places = linePlaces(edges.layout)
                if let last, let moved = shift(from: last.places, to: places) {
                    if last.request > 0, moved < 1 { atEnd = true }
                    if abs(moved) >= 1 { shortfall = max(0, abs(last.request) - abs(moved)) }
                }
                guard let window = edges.layout.first, let top = value(after: " top ", in: window),
                    let bottom = value(after: " bottom ", in: window)
                else { return }
                var need: CGFloat = 0
                for cut in edges.cuts {
                    guard let span = verticalSpan(cut, after: " at y ") else { continue }
                    let clear = cut.hasPrefix("top edge:") ? span.upperBound - top : span.upperBound - (bottom - FrameEdges.gap)
                    need = max(need, clear + 2)
                }
                guard need > 0 else { return }
                // Lines only: a taller element is a picture or a card, which the next reading checks in its own way.
                let lines = edges.layout.dropFirst().compactMap { verticalSpan($0, after: "y ") }.filter {
                    $0.upperBound - $0.lowerBound <= 60
                }
                func clears(_ move: CGFloat) -> Bool {
                    lines.allSatisfy { span in
                        let height = span.upperBound - span.lowerBound
                        let moved = CGRect(x: 0, y: span.lowerBound - move, width: 1, height: height)
                        return FrameEdges.line(moved, top: top, bottom: bottom, crop: crop).isEmpty
                    }
                }
                let first = max(need, shortest)
                // At the page's end only a drop (a negative lift) can still move the lines off the edges.
                let lifts = atEnd ? [] : Array(stride(from: first, through: first + 300, by: 1))
                let drops = Array(stride(from: -shortest, through: -300, by: -1))
                let found = (lifts + drops).first(where: clears) ?? (atEnd ? -shortest : first)
                let lift = found + (found > 0 ? shortfall : -shortfall)
                last = (lift, places)
                #if os(macOS)
                    app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.65))
                        .scroll(byDeltaX: 0, deltaY: -lift)
                #else
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.65))
                    start.press(
                        forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -lift)),
                        withVelocity: .slow, thenHoldForDuration: 0.25)
                #endif
            }
        }

        /// Each layout line's top, keyed by the rest of the line (its x range, kind, id and label), which a vertical
        /// scroll leaves alone.
        private static func linePlaces(_ layout: [String]) -> [String: CGFloat] {
            var places: [String: CGFloat] = [:]
            for line in layout.dropFirst() {
                guard let span = verticalSpan(line, after: "y "), let gap = line.dropFirst(2).firstIndex(of: " ") else {
                    continue
                }
                places[String(line[gap...])] = span.lowerBound
            }
            return places
        }

        /// How far the page moved up between two readings: the commonest shift of the lines in both.
        private static func shift(from before: [String: CGFloat], to after: [String: CGFloat]) -> CGFloat? {
            let shifts = before.compactMap { key, y in after[key].map { (y - $0).rounded() } }
            let counts = Dictionary(shifts.map { ($0, 1) }, uniquingKeysWith: +)
            return counts.max { $0.value < $1.value }?.key
        }

        /// The number after `label` in a layout line ("window y 0–956 x 0–440 top 116 bottom 873").
        private static func value(after label: String, in line: String) -> CGFloat? {
            guard let range = line.range(of: label) else { return nil }
            return Double(line[range.upperBound...].prefix { $0.isNumber || $0 == "-" }).map { CGFloat($0) }
        }

        /// The y range after `marker`: a cut's ("… at y 867–911 x 32–206", after " at y ") or a layout line's
        /// ("y 95–139 x 16–95 48 - «…»", after its leading "y ").
        private static func verticalSpan(_ text: String, after marker: String) -> ClosedRange<CGFloat>? {
            let range: Range<String.Index>?
            if marker == "y " {
                range = text.hasPrefix(marker) ? text.range(of: marker) : nil
            } else {
                range = text.range(of: marker, options: .backwards)
            }
            guard let range else { return nil }
            let bounds = text[range.upperBound...].prefix { $0 != " " }.split(separator: "–").compactMap { Double($0) }
            guard bounds.count == 2, bounds[0] <= bounds[1] else { return nil }
            return CGFloat(bounds[0])...CGFloat(bounds[1])
        }
    #endif
}
