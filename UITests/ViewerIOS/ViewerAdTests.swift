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
        }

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
