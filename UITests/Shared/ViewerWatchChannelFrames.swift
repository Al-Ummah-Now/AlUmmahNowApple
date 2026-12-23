import XCTest

// iPhone, iPad and Mac only: Apple TV's watch page is the full-screen player, without the channel row.
#if os(iOS) || os(macOS)
    /// Review frames of the watch page's channel row (iPhone, iPad, Mac): the page with the row under the title, an Up next
    /// card with its channel line, and the channel's page the row's name opens.
    @MainActor
    enum ViewerWatchChannelFrames {
        static func record(_ test: XCTestCase, language: String, theme: String) {
            #if os(macOS)
                // The store watch frame's height (ViewerMac/StoreScreenshots.swift): it ends between two Up next cards.
                let height = "\(Int(StoreScreenshot.viewerWatchHeight))"
                let app = StoreScreenshot.launch(language, theme, extra: ["-AUNWatchWindowHeight", height])
                let watch = app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch
                ViewerNavigationFrames.open(watch, in: app)
            #else
                // The video under the id Up next and the home rails list it by, so Up next leaves it out. On an iPhone
                // the khutbah, whose two chapters leave room under the player for the channel row and the first Up
                // next card's title (the recitation's three do not).
                let phone = UIDevice.current.userInterfaceIdiom == .phone
                let app = StoreScreenshot.launch(
                    language, theme, extra: ["-AUNOpenVideo", phone ? FixtureIDs.shortVideo : FixtureIDs.firstVideo])
            #endif
            let link = app.buttons["watch-channel-link"].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 30), app.debugDescription)
            XCTAssertTrue(app.staticTexts["watch-channel-subscribers"].firstMatch.waitForExistence(timeout: 15))
            #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .phone {
                    rowUnderPlayer(app)
                } else {
                    // The channel row where the title was, with the description and Up next under it.
                    let title = app.staticTexts["watch-title"].firstMatch
                    scroll(app, at: link, by: -(link.frame.minY - title.frame.minY))
                }
            #endif
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: 50, name: "watch-channel"), edgeAttempts: 6,
                adjustEdges: fit(app))

            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "card-channel-")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription)
            #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .phone {
                    // The Up next heading just under the player, the chapters wholly above it, the first card whole.
                    align(app.staticTexts["watch-up-next"].firstMatch, at: pageTop(app) + 8, in: app)
                } else {
                    // The player scrolls with an iPad page: the first card's channel line just above the bottom.
                    scroll(app, at: card, by: app.frame.maxY - FrameEdges.gap - 16 - card.frame.maxY)
                }
            #else
                reveal(card, in: app)
            #endif
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: 51, name: "watch-up-next"), edgeAttempts: 6,
                adjustEdges: fit(app))

            #if os(iOS)
                // Back to the top: the player stays at the top of an iPhone screen, and the row could sit under it.
                for _ in 0..<4 { scroll(app, at: link, by: 300) }
            #else
                reveal(link, in: app)
            #endif
            ViewerNavigationFrames.open(link, in: app)
            XCTAssertTrue(
                app.buttons["viewer-channel-tab-home"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
            XCTAssertTrue(
                app.descendants(matching: .any)["video-card-fixture-7"].firstMatch.waitForExistence(timeout: 30),
                app.debugDescription)
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: 52, name: "watch-channel-page"), edgeAttempts: 6,
                adjustEdges: fit(app))
            app.terminate()
        }

        /// Scrolls the page by exactly what the first cut needs (FrameEdges' rules): a line or a cropped card whole on
        /// screen, the text bands of a card that may run past the bottom (its title on the art, its badge and title)
        /// whole on screen. Each step reads the frame again, so a step that lands another cut is corrected by the next.
        static func fit(_ app: XCUIApplication) -> (Int, FrameEdges.Reading) -> Void {
            let last = LastStep()
            return { _, edges in
                guard let cut = edges.cuts.first, let bounds = edges.layout.first.flatMap(edgesOf),
                    let frame = frameOf(cut)
                else { return }
                // The same cut after a step means the page could not move that way (its top or end): go the other way.
                let stuck = last.cut == cut
                let limit = bounds.bottom - FrameEdges.gap
                var delta: CGFloat
                if cut.hasPrefix("top") {
                    delta = bounds.top - frame.minY + 6
                } else if isCard(cut) {
                    #if os(macOS)
                        delta = -(frame.maxY - limit + 6)
                    #else
                        // Up: the card's text bands above the edge. Down: its title on the art below the screen.
                        let art = min(frame.width * 9 / 16, frame.height)
                        let titleOnArt = frame.minY + art * 0.33
                        let up = titleOnArt > limit ? -(titleOnArt - limit + 6) : -(frame.maxY - limit + 6)
                        let down = bounds.bottom - (frame.minY + art * 0.05) + 4
                        delta = down > 0 && down < -up ? down : up
                        if stuck, let previous = last.delta, (previous > 0) == (delta > 0) {
                            delta = delta > 0 ? up : down
                        }
                    #endif
                } else {
                    delta = -(frame.maxY - limit + 6)
                }
                last.cut = cut
                last.delta = delta
                scroll(app, x: frame.midX, by: delta)
            }
        }

        /// The previous step of a fit: the cut it answered and how far it scrolled.
        private final class LastStep {
            var cut: String?
            var delta: CGFloat?
        }

        private static func isCard(_ cut: String) -> Bool {
            cut.contains(" up-next-") || cut.contains(" video-card-") || cut.contains(" home-hero ")
        }

        /// "window … top T bottom B", the first line of a reading's layout.
        private static func edgesOf(_ line: String) -> (top: CGFloat, bottom: CGFloat)? {
            let words = line.split(separator: " ")
            guard let top = words.firstIndex(of: "top"), let bottom = words.firstIndex(of: "bottom"),
                top + 1 < words.count, bottom + 1 < words.count, let upper = Double(words[top + 1]),
                let lower = Double(words[bottom + 1])
            else { return nil }
            return (CGFloat(upper), CGFloat(lower))
        }

        /// "… at y A–B x C–D", the end of a cut.
        private static func frameOf(_ cut: String) -> CGRect? {
            guard let at = cut.range(of: " at y ", options: .backwards) else { return nil }
            let parts = cut[at.upperBound...].split(separator: " ")
            guard parts.count >= 3 else { return nil }
            func range(_ text: Substring) -> (CGFloat, CGFloat)? {
                let ends = text.split(separator: "–").compactMap { Double($0) }
                return ends.count == 2 ? (CGFloat(ends[0]), CGFloat(ends[1])) : nil
            }
            guard let y = range(parts[0]), let x = range(parts[2]) else { return nil }
            return CGRect(x: x.0, y: y.0, width: x.1 - x.0, height: y.1 - y.0)
        }

        #if os(iOS)
            /// On an iPhone, where the player stays at the top: the channel row just under it, the title, views and menu
            /// wholly above, so nothing shows cut in half where the page meets the player. Nothing on an iPad.
            static func rowUnderPlayer(_ app: XCUIApplication) {
                guard UIDevice.current.userInterfaceIdiom == .phone else { return }
                align(app.otherElements["watch-channel"].firstMatch, at: pageTop(app) + 2, in: app)
            }

            /// The top of the page's visible part on an iPhone: the bottom of the player and its controls, which stay
            /// put while the page scrolls under them (FrameEdges reads the same edge).
            private static func pageTop(_ app: XCUIApplication) -> CGFloat {
                let pinned = app.otherElements["watch-pinned-player"].firstMatch
                XCTAssertTrue(pinned.exists, app.debugDescription)
                return pinned.frame.maxY
            }

            /// Scrolls until `element`'s top is at `y`, within a few points.
            private static func align(_ element: XCUIElement, at y: CGFloat, in app: XCUIApplication) {
                XCTAssertTrue(element.waitForExistence(timeout: 15), app.debugDescription)
                for _ in 0..<4 {
                    let delta = y - element.frame.minY
                    if abs(delta) <= 3 { return }
                    scroll(app, at: element, by: delta)
                }
            }
        #endif

        /// Scrolls until `element` is on screen, a few steps at most.
        private static func reveal(_ element: XCUIElement, in app: XCUIApplication) {
            #if os(macOS)
                let bounds = app.windows.firstMatch.frame
            #else
                let bounds = app.frame
            #endif
            for _ in 0..<8 {
                let frame = element.frame
                if frame.minY >= bounds.minY + 60, frame.maxY <= bounds.maxY - 40 { return }
                scroll(app, at: element, by: frame.midY > bounds.midY ? -220 : 220)
            }
        }

        private static func scroll(_ app: XCUIApplication, at element: XCUIElement, by delta: CGFloat) {
            scroll(app, x: element.frame.midX, by: delta)
        }

        /// Moves the page under `x` (its own column: on the Mac and an iPad in landscape, Up next scrolls beside the
        /// player) by `delta` points: positive shows what is above.
        private static func scroll(_ app: XCUIApplication, x: CGFloat, by delta: CGFloat) {
            guard abs(delta) >= 1 else { return }
            #if os(macOS)
                let window = app.windows.firstMatch
                let bounds = window.frame
                let column = CGVector(dx: min(max((x - bounds.minX) / max(bounds.width, 1), 0.05), 0.95), dy: 0.65)
                window.coordinate(withNormalizedOffset: column).scroll(byDeltaX: 0, deltaY: delta)
            #else
                // The app's coordinates, not its first window's: on an iPad that window is not the one that scrolls.
                let bounds = app.frame
                let column = CGVector(dx: min(max((x - bounds.minX) / max(bounds.width, 1), 0.05), 0.95), dy: 0.65)
                let start = app.coordinate(withNormalizedOffset: column)
                // A drag moves the page by its length less the touch slop (about 10 points), so add the slop back.
                let slop: CGFloat = 10
                let drag = delta + (delta > 0 ? slop : -slop)
                start.press(
                    forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: drag)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
            #endif
        }
    }
#endif
