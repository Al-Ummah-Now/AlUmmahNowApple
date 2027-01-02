#if os(iOS) || os(macOS)
    import XCTest

    /// Our own ads as a viewer meets them, in English and Arabic.
    final class ViewerAdTests: XCTestCase {
        private typealias Ads = ViewerAdFrames

        override func setUp() { continueAfterFailure = false }

        /// Some texts mark a name's own direction with invisible signs.
        private func plain(_ text: String) -> String { text.filter { !("\u{2066}"..."\u{2069}").contains($0) } }

        @MainActor private func text(_ app: XCUIApplication, _ id: String) -> String {
            let element = app.staticTexts[id].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 10), id)
            #if os(macOS)
                return plain(element.label.isEmpty ? element.value as? String ?? "" : element.label)
            #else
                return plain(element.label)
            #endif
        }

        @MainActor func testTheCardOnHomeSaysItIsAnAdAndHides() {
            for (language, region, open, from) in [
                ("en", "Ad from Dalw Water Trust", "Open dalw.example", "Dalw Water Trust. It paid for this ad."),
                (
                    "ar", "إعلان من أمانة دلو للمياه", "فتح dalw.example",
                    "أمانة دلو للمياه، وهي الجهة التي دفعت ثمن هذا الإعلان."
                ),
            ] {
                let app = Ads.launch(language, "dark", ad: "sponsor")
                let card = Ads.card(app)
                Ads.scroll(app, to: card)
                XCTAssertEqual(plain(card.label), region)
                // The label, then the whole name.
                XCTAssertEqual(text(app, "ad-label"), language == "en" ? "Ad" : "إعلان")
                XCTAssertEqual(text(app, "ad-sponsor"), language == "en" ? "Dalw Water Trust" : "أمانة دلو للمياه")
                Ads.checkCard(app, language)
                let link = Ads.element(app, "ad-open")
                XCTAssertEqual(plain(link.label), open)
                // The picture is at the start of the line: left in English, right in Arabic.
                let picture = Ads.element(app, "ad-picture")
                XCTAssertEqual(picture.frame.midX < link.frame.midX, language == "en")
                Ads.press(Ads.element(app, "ad-menu"))
                Ads.press(Ads.item(app, "ad-about"))
                XCTAssertEqual(text(app, "ad-about-from"), from)
                Ads.press(Ads.element(app, "ad-about-hide"))
                XCTAssertTrue(card.waitForNonExistence(timeout: 10))
                app.terminate()
            }
        }

        /// A long name once lay on the headline: each text has its own place, on both pages and in a very large text size.
        @MainActor func testNoTextOfALongAdLiesOnAnother() {
            var pages: [(String, [String])] = [("home", []), ("watch", ["-AUNOpenVideo", "fixture-ads"])]
            #if os(iOS)
                pages.append(
                    ("large text", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]))
            #endif
            for language in ["en", "ar"] {
                for (page, more) in pages {
                    let app = Ads.launch(language, "light", ad: "long", more)
                    Ads.scroll(app, to: page == "large text" ? Ads.element(app, "ad-open") : Ads.card(app))
                    Ads.checkCard(app, "\(language) \(page)")
                    app.terminate()
                }
            }
        }

        @MainActor func testTheCardOnTheVideoPageComesBeforeUpNext() {
            let app = Ads.launch("en", "dark", ad: "own", ["-AUNOpenVideo", "fixture-ads"])
            let card = Ads.card(app)
            Ads.scroll(app, to: card)
            // Our own ads carry the same label.
            XCTAssertEqual(plain(card.label), "Ad from Dalw Water Trust")
            XCTAssertGreaterThan(card.frame.minY, Ads.element(app, "watch-title").frame.maxY)
            Ads.press(Ads.element(app, "ad-menu"))
            Ads.press(Ads.item(app, "ad-hide"))
            // On a Mac Home is open in a window of its own, with the same ad: it goes there too.
            XCTAssertTrue(card.waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.descendants(matching: .any)["ad-card"].firstMatch.waitForNonExistence(timeout: 10))
        }

        /// Ads are on, and the server allows none on this video. The same look at a video that allows them finds its card, so
        /// a card here would be found too.
        @MainActor func testAVideoThatAllowsNoAdsHasNone() {
            for (video, hasAd) in [("fixture-ads", true), ("fixture-1", false)] {
                let app = Ads.launch("en", "dark", ad: "sponsor", ["-AUNOpenVideo", video])
                Ads.scroll(app, to: Ads.element(app, hasAd ? "ad-card" : "watch-up-next"))
                XCTAssertEqual(Ads.card(app).waitForExistence(timeout: 3), hasAd, video)
                app.terminate()
            }
        }

        #if os(iOS)
            /// The video page loads again when the person comes back to it: still the same opening, with the same ad.
            @MainActor func testComingBackToTheVideoKeepsItsAd() {
                let app = Ads.launch("en", "dark", ad: "turns", ["-AUNOpenVideo", "fixture-ads"])
                let card = Ads.card(app)
                Ads.scroll(app, to: card)
                XCTAssertEqual(plain(card.label), "Ad from Dalw Water Trust 1")
                let channel = Ads.element(app, "watch-channel-link")
                for _ in 0..<6 where !channel.isHittable { app.swipeDown(velocity: .slow) }
                channel.tap()
                XCTAssertTrue(card.waitForNonExistence(timeout: 15))
                let back = app.navigationBars.buttons["BackButton"]
                XCTAssertTrue(back.waitForExistence(timeout: 15))
                back.tap()
                Ads.scroll(app, to: card)
                XCTAssertEqual(plain(card.label), "Ad from Dalw Water Trust 1")
            }

            @MainActor func testAboutKeepsItsTitleAndCloseAtTheLargestTextSize() {
                let app = Ads.launch(
                    "en", "dark", ad: "long",
                    ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
                let menu = Ads.element(app, "ad-menu")
                Ads.scroll(app, to: menu)
                Ads.press(menu)
                Ads.press(Ads.item(app, "ad-about"))
                let title = Ads.element(app, "ad-about-title")
                XCTAssertTrue(title.waitForExistence(timeout: 10))
                XCUIDevice.shared.orientation = .landscapeLeft
                defer { XCUIDevice.shared.orientation = .portrait }
                let close = Ads.element(app, "ad-about-close")
                let hide = Ads.element(app, "ad-about-hide")
                for _ in 0..<20 where !hide.isHittable { app.swipeUp(velocity: .slow) }
                XCTAssertTrue(hide.isHittable)
                XCTAssertTrue(title.isHittable)
                XCTAssertLessThan(title.frame.maxY, app.frame.height * 0.4)
                Ads.press(close)
                XCTAssertTrue(title.waitForNonExistence(timeout: 10))
            }
        #endif

        @MainActor func testWithoutAdsThePagesHaveNoPlaceForOne() {
            for (ad, more) in [("off", []), ("none", []), ("off", ["-AUNOpenVideo", "fixture-ads"])] as [(String, [String])] {
                let app = Ads.launch("en", "dark", ad: ad, more)
                if more.isEmpty {
                    ViewerShortsFrames.scroll(app, to: app.buttons["short-card-fixture-5"].firstMatch)
                } else {
                    XCTAssertTrue(Ads.element(app, "watch-title").waitForExistence(timeout: 30))
                }
                XCTAssertFalse(Ads.card(app).exists, ad)
                app.terminate()
            }
        }
    }
#endif
