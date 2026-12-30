import XCTest

#if os(macOS) || os(iOS)
    /// Where parts of the window are, with everything in its header: the title, the buttons, the search field and the Mac's
    /// traffic lights. After a language change they have to be where a fresh start in that language puts them: a page that
    /// keeps an empty strip beside it, or a header laid out for the other direction, is found this way.
    @MainActor struct WindowPlaces {
        private let ids: [String]
        private let parts: [String: CGRect]

        /// The places of `ids` and of the header in the app's first window, once they stop moving.
        init(_ app: XCUIApplication, _ ids: [String]) {
            self.ids = ids
            for id in ids {
                XCTAssertTrue(Self.part(app, id).waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
            }
            var last = Self.read(app, ids)
            var still = 0
            for _ in 0..<30 where still < 3 {
                usleep(300_000)
                let now = Self.read(app, ids)
                still = now == last ? still + 1 : 0
                last = now
            }
            parts = last
            #if os(macOS)
                // Not on iPad: a narrow sidebar full of buttons has no title.
                let hasTitle = parts.keys.contains { $0.hasPrefix("header text") }
                XCTAssertTrue(hasTitle, "no title in the header: \(parts)\n\(app.debugDescription)")
            #endif
        }

        /// The header's own parts may end up to 4 points beside their place in a fresh window; the page may not move.
        func check(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
            var now: [String: CGRect] = [:]
            for _ in 0..<20 {
                now = Self.read(app, ids)
                if wrong(now).isEmpty { return }
                usleep(500_000)
            }
            XCTFail("after the change \(wrong(now)), after a start \(parts), everything now \(now)", file: file, line: line)
        }

        private func wrong(_ now: [String: CGRect]) -> [String: CGRect] {
            parts.filter { id, place in
                guard let other = now[id] else { return true }
                return abs(other.minX - place.minX) > 4 || abs(other.maxX - place.maxX) > 4
            }
            .reduce(into: [:]) { $0[$1.key] = now[$1.key] ?? .null }
        }

        private static func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        private static func read(_ app: XCUIApplication, _ ids: [String]) -> [String: CGRect] {
            // A part that is away for a moment is left out instead of failing the test.
            guard let window = (try? app.windows.firstMatch.snapshot())?.frame.origin else { return [:] }
            var places = ids.reduce(into: [String: CGRect]()) {
                $0[$1] = (try? part(app, $1).snapshot())?.frame
            }
            #if os(macOS)
                places["traffic lights"] = (try? part(app, XCUIIdentifierCloseWindow).snapshot())?.frame
                let headers = app.windows.firstMatch.toolbars.allElementsBoundByIndex
                // The title belongs to the window, not to its toolbar.
                for title in app.windows.firstMatch.children(matching: .staticText).allElementsBoundByIndex {
                    guard let title = try? title.snapshot() else { continue }
                    for (name, place) in inHeader(title) { places[name] = place }
                }
            #else
                let headers = app.navigationBars.allElementsBoundByIndex
            #endif
            for header in headers {
                guard let tree = try? header.snapshot() else { continue }
                for (name, place) in inHeader(tree) where places[name] == nil { places[name] = place }
            }
            return places.mapValues { $0.offsetBy(dx: -window.x, dy: -window.y).integral }
        }

        /// The header's texts and controls by their names, which are the same in both windows.
        private static func inHeader(_ item: XCUIElementSnapshot) -> [(String, CGRect)] {
            let kind: String? =
                switch item.elementType {
                case .staticText: "text"
                case .button, .popUpButton, .menuButton: "button"
                case .searchField: "search"
                default: nil
                }
            if let kind, item.frame.width > 0 {
                let words = [item.identifier, item.label, item.title, item.value as? String ?? ""]
                return [("header \(kind) \(words.first { !$0.isEmpty } ?? "")", item.frame)]
            }
            return item.children.flatMap(inHeader)
        }
    }
#endif
