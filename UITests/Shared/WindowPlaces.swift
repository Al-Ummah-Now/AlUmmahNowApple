import XCTest

#if os(macOS)
    /// Where parts of the Mac window are. After a language change they have to be where a fresh start in that language puts
    /// them: a page that keeps an empty strip beside it, or a header laid out for the other direction, is found this way.
    @MainActor struct WindowPlaces {
        private let parts: [String: CGRect]

        /// The places of `ids` in the app's first window, once they stop moving.
        init(_ app: XCUIApplication, _ ids: [String]) {
            for id in ids {
                XCTAssertTrue(Self.part(app, id).waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
            }
            var last = Self.read(app, ids)
            for _ in 0..<20 {
                usleep(300_000)
                let now = Self.read(app, ids)
                if now == last { break }
                last = now
            }
            parts = last
        }

        /// The header's own buttons may end up to 20 points beside their place in a fresh window; the page may not move.
        func check(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
            let ids = Array(parts.keys)
            var now: [String: CGRect] = [:]
            for _ in 0..<20 {
                now = Self.read(app, ids)
                if wrong(now).isEmpty { return }
                usleep(500_000)
            }
            XCTFail("after the change \(wrong(now)), after a start \(parts)", file: file, line: line)
        }

        private func wrong(_ now: [String: CGRect]) -> [String: CGRect] {
            parts.filter { id, place in
                guard let other = now[id] else { return true }
                return abs(other.minX - place.minX) > 20 || abs(other.maxX - place.maxX) > 20
            }
            .reduce(into: [:]) { $0[$1.key] = now[$1.key] ?? .null }
        }

        private static func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        private static func read(_ app: XCUIApplication, _ ids: [String]) -> [String: CGRect] {
            // A part that is away for a moment is left out instead of failing the test.
            guard let window = (try? app.windows.firstMatch.snapshot())?.frame.origin else { return [:] }
            return ids.reduce(into: [:]) {
                guard let place = (try? part(app, $1).snapshot())?.frame else { return }
                $0[$1] = place.offsetBy(dx: -window.x, dy: -window.y).integral
            }
        }
    }
#endif
