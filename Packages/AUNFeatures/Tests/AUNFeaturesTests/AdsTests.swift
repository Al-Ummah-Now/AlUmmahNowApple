#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import Foundation
    import Testing

    @testable import AUNFeatures

    /// Answers with the ads it was given and keeps what was counted.
    private final class Ads: AdsServicing, @unchecked Sendable {
        private let lock = NSLock()
        private var on: Bool
        private var held: [SponsorAd]
        private var asks: [String] = []
        private var messages: [AdCount] = []
        /// What happens while the server thinks.
        var meanwhile: (@Sendable () async -> Void)?

        init(on: Bool = true, _ ads: [SponsorAd]) {
            self.on = on
            held = ads
        }

        var asked: [String] { lock.withLock { asks } }
        var counted: [AdCount] { lock.withLock { messages } }
        func answer(_ ads: [SponsorAd]) { lock.withLock { held = ads } }

        func turn(_ isOn: Bool) { lock.withLock { on = isOn } }

        var wasOn: Bool { lock.withLock { on } }
        func mayHave(_ surface: AdSurface, hidden: Set<String>) -> Bool {
            lock.withLock { on && held.contains { !hidden.contains($0.id) } }
        }
        func isOn() async -> Bool { wasOn }
        func ads(_ surface: AdSurface, platform: AdPlatform, language: AppLanguage) async -> [SponsorAd] {
            lock.withLock { asks.append("\(surface.rawValue) \(platform.rawValue) \(language.rawValue)") }
            await meanwhile?()
            return lock.withLock { held }
        }
        func count(_ message: AdCount) async { lock.withLock { messages.append(message) } }

        /// Counts are sent in a task of their own.
        func waitForCounts(_ number: Int) async {
            for _ in 0..<200 where counted.count < number { try? await Task.sleep(for: .milliseconds(10)) }
        }
    }

    private let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
    private func card(at y: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: 400, height: 150) }
    private func slot(at y: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: 400, height: 0) }

    private func ad(_ id: String) -> SponsorAd {
        var ad = FixtureAdsService.ad(language: .en)
        ad.id = id
        return ad
    }

    @MainActor private final class Clock {
        var now = Date()
    }

    @MainActor @Suite struct PageAdTests {
        private let clock = Clock()
        private let hidden = HiddenAds(defaults: nil)

        private func model(_ service: (any AdsServicing)?, _ surface: AdSurface = .home, platform: AdPlatform? = .ios)
            -> PageAdModel
        {
            let clock = clock
            return PageAdModel(surface, service: service, platform: platform, hidden: hidden, now: { clock.now }, random: { 0 })
        }

        private func opening(_ language: AppLanguage = .en, account: Int = 0, ready: Bool = true) -> PageAdModel.Opening {
            .init(language: language, account: account, isReady: ready)
        }

        @Test func aPageFurtherDownGetsItsCard() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            await model.open(opening(.ar))
            #expect(model.shown?.id == "a")
            #expect(ads.asked == ["home ios ar"])
        }

        @Test func everyReasonForNoCard() async {
            for (why, service, platform, ready) in [
                ("no service", nil, AdPlatform.ios, true), ("no platform", Ads([ad("a")]), nil, true),
                ("switched off", Ads(on: false, [ad("a")]), .ios, true), ("page not ready", Ads([ad("a")]), .ios, false),
                ("nothing to show", Ads([]), .ios, true),
            ] as [(String, Ads?, AdPlatform?, Bool)] {
                let model = model(service, platform: platform)
                await model.open(opening(ready: ready))
                #expect(model.shown == nil && model.space == 0, "\(why)")
                if why != "nothing to show" { #expect(service?.asked.isEmpty ?? true, "\(why)") }
            }
            hidden.hide("a")
            let model = model(Ads([ad("a")]))
            await model.open(opening())
            #expect(model.shown == nil)
        }

        @Test func aCardNeverMovesWhatIsOnTheScreen() async {
            for place in [CGFloat(300), -400] {
                let model = model(Ads([ad("a")]))
                model.moved(card: slot(at: place), viewport: screen)
                await model.open(opening())
                #expect(model.shown == nil && model.space == 0)
                model.moved(card: slot(at: 799), viewport: screen)
                #expect(model.shown == nil)
                // Scrolled so that the place is under the screen's edge.
                model.moved(card: slot(at: 800), viewport: screen)
                #expect(model.shown?.id == "a")
            }
        }

        @Test func atTheEndOfThePageACardMovesNothing() async {
            let model = model(Ads([ad("a")]), .watch)
            model.setNothingUnder(true)
            model.moved(card: slot(at: 300), viewport: screen)
            await model.open(opening())
            #expect(model.shown?.id == "a")
        }

        @Test func upNextWaitsForTheCardAndThenNoLonger() async {
            let model = model(Ads([ad("a")]), .watch)
            #expect(model.isHolding)
            model.moved(card: slot(at: 300), viewport: screen)
            await model.open(opening())
            #expect(model.shown?.id == "a" && !model.isHolding)
            // No ad after all: "Up next" comes at once.
            let none = Ads([ad("a")])
            let empty = self.model(none, .watch)
            #expect(empty.isHolding)
            none.answer([])
            await empty.open(opening())
            #expect(empty.shown == nil && !empty.isHolding)
            // Ads are off, or this is Home: nothing ever waits.
            #expect(!self.model(Ads(on: false, []), .watch).isHolding)
            #expect(!self.model(nil, .watch).isHolding)
            #expect(!self.model(Ads([ad("a")]), .home).isHolding)
            // Ads are on, but the last list is known to have none, or only hidden ones.
            #expect(!self.model(Ads([]), .watch).isHolding)
            hidden.hide("a")
            #expect(!self.model(Ads([ad("a")]), .watch).isHolding)
        }

        @Test func aSlowAnswerComesTooLateForAPlaceOnTheScreen() async {
            let ads = Ads([ad("a")])
            ads.meanwhile = { try? await Task.sleep(for: .milliseconds(1_400)) }
            let model = model(ads, .watch)
            model.moved(card: slot(at: 300), viewport: screen)
            await model.open(opening())
            #expect(!model.isHolding && model.shown == nil)
            model.moved(card: slot(at: 900), viewport: screen)
            #expect(model.shown?.id == "a")
        }

        @Test func theSameOpeningKeepsItsCardAndAnotherAsksAgain() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            await model.open(opening())
            ads.answer([ad("b")])
            clock.now += 299
            await model.open(opening())
            #expect(model.shown?.id == "a" && ads.asked.count == 1)
            // Back after 5 minutes.
            clock.now += 1
            await model.open(opening())
            #expect(model.shown?.id == "b" && ads.asked.count == 2)
            await model.open(opening(.ar))
            #expect(ads.asked.last == "home ios ar")
            await model.open(opening(.ar, account: 1))
            #expect(ads.asked.count == 4)
            await model.open(opening(.ar, account: 1, ready: false))
            #expect(model.shown == nil)
        }

        /// The card is counted once, however long the app was away.
        @Test func aDrawnCardStaysUntilThePageIsLeft() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            await model.open(opening())
            model.moved(card: card(at: 300), viewport: screen)
            model.wasSeen()
            ads.answer([ad("b")])
            model.isAway = true
            clock.now += 7_200
            model.isAway = false
            await model.open(opening())
            model.wasSeen()
            await ads.waitForCounts(1)
            try? await Task.sleep(for: .milliseconds(50))
            #expect(model.shown?.id == "a" && ads.asked.count == 1 && ads.counted.count == 1)
            // To another page and back much later: another opening.
            model.isCovered = true
            clock.now += 7_200
            model.isCovered = false
            await model.open(opening())
            #expect(ads.asked.count == 2)
        }

        @Test func nothingIsAskedWhileTheAppIsAway() async {
            let ads = Ads([ad("a")])
            let model = model(ads, .watch)
            model.isAway = true
            await model.open(opening())
            #expect(ads.asked.isEmpty && model.shown == nil)
            model.isAway = false
            await model.open(opening())
            #expect(ads.asked.count == 1 && model.shown?.id == "a")
        }

        /// Another page's check said no, or the person left the app: a card nobody has seen does not come.
        @Test func aNoReachesACardThatWaits() async {
            for isInPlace in [true, false] {
                let ads = Ads([ad("a")])
                let model = model(ads)
                if !isInPlace { model.moved(card: slot(at: 300), viewport: screen) }
                await model.open(opening())
                #expect((model.shown != nil) == isInPlace)
                ads.turn(false)
                model.moved(card: isInPlace ? card(at: 1_200) : slot(at: 900), viewport: screen)
                try? await Task.sleep(for: .milliseconds(50))
                #expect(model.shown == nil && ads.asked.count == 1, "\(isInPlace)")
            }
        }

        @Test func anOldAnswerIsNeverShown() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            model.moved(card: slot(at: 300), viewport: screen)
            await model.open(opening())
            clock.now += 300
            ads.answer([ad("b")])
            model.moved(card: slot(at: 900), viewport: screen)
            #expect(model.shown == nil)
            for _ in 0..<200 where model.shown == nil { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(model.shown?.id == "b" && ads.asked.count == 2)
        }

        /// The card is in the page, far under the screen, until the person comes to it.
        @Test func aCardNobodyHasSeenIsCheckedWhenItIsFirstDrawn() async {
            for (why, wait, ends) in [("too old", 300, 9_000), ("over", 60, 30)] as [(String, TimeInterval, TimeInterval)] {
                var first = ad("a")
                first.endsAt = clock.now + ends
                let ads = Ads([first])
                let model = model(ads)
                await model.open(opening())
                model.moved(card: card(at: 5_000), viewport: screen)
                #expect(model.shown?.id == "a")
                clock.now += wait
                ads.answer([ad("b")])
                // Half a screen away: it goes, and another is asked for.
                model.moved(card: card(at: 1_200), viewport: screen)
                #expect(model.shown == nil && model.space == 0, "\(why)")
                for _ in 0..<200 where model.shown == nil { try? await Task.sleep(for: .milliseconds(10)) }
                #expect(model.shown?.id == "b" && ads.asked.count == 2, "\(why)")
                model.moved(card: card(at: 500), viewport: screen)
                #expect(model.shown?.id == "b", "\(why)")
            }
        }

        @Test func anOldCardThatJumpsOntoTheScreenGoesAndNothingMoves() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            await model.open(opening())
            clock.now += 300
            ads.answer([])
            model.moved(card: card(at: 400), viewport: screen)
            #expect(model.shown == nil && model.space == 150)
        }

        @Test func onceDrawnACardStays() async {
            var first = ad("a")
            first.endsAt = clock.now + 60
            let ads = Ads([first])
            let model = model(ads)
            await model.open(opening())
            model.moved(card: card(at: 700), viewport: screen)
            clock.now += 3_000
            for y in [CGFloat(300), -400, 900, 200] { model.moved(card: card(at: y), viewport: screen) }
            #expect(model.shown?.id == "a" && ads.asked.count == 1)
        }

        @Test func aCardThatLeavesTheScreenItIsOnKeepsItsSpaceUntilNobodySeesIt() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            await model.open(opening())
            model.moved(card: card(at: 300), viewport: screen)
            ads.answer([])
            await model.open(opening(account: 1))
            #expect(model.shown == nil && model.space == 150)
            model.moved(card: card(at: 800), viewport: screen)
            #expect(model.space == 0)
        }

        @Test func hidingClosesTheSpaceAndLasts() async {
            let model = model(Ads([ad("a")]))
            await model.open(opening())
            model.moved(card: card(at: 300), viewport: screen)
            model.hide()
            #expect(model.shown == nil && model.space == 0 && hidden.ids == ["a"])
            clock.now += 400
            await model.open(opening())
            #expect(model.shown == nil)
        }

        /// Home in one window, the video page in another.
        @Test func hidingTakesTheAdFromEveryPage() async {
            for (why, y, covered, space) in [
                ("under the screen", 900, false, 0), ("on the screen", 300, false, 150), ("behind a page", 300, true, 0),
            ] as [(String, CGFloat, Bool, CGFloat)] {
                let hidden = HiddenAds(defaults: nil)
                let pages = [AdSurface.home, .watch].map {
                    PageAdModel($0, service: Ads([ad("a")]), platform: .macos, hidden: hidden, random: { 0 })
                }
                for page in pages { await page.open(opening()) }
                pages[0].moved(card: card(at: y), viewport: screen)
                pages[0].isCovered = covered
                #expect(pages.allSatisfy { $0.shown?.id == "a" }, "\(why)")
                pages[1].hide()
                #expect(pages[1].shown == nil && pages[1].space == 0, "\(why)")
                #expect(pages[0].shown == nil && pages[0].space == space, "\(why)")
            }
        }

        @Test func anAdHiddenElsewhereWhileItWaitsNeverComes() async {
            let waiting = model(Ads([ad("a")]))
            waiting.moved(card: slot(at: 300), viewport: screen)
            await waiting.open(opening())
            let other = model(Ads([ad("a")]), .watch)
            await other.open(opening())
            other.hide()
            waiting.moved(card: slot(at: 900), viewport: screen)
            #expect(waiting.shown == nil)
        }

        @Test func anotherAdStaysWhenOneIsHidden() async {
            let (one, two) = (model(Ads([ad("a")])), model(Ads([ad("b")]), .watch))
            await one.open(opening())
            await two.open(opening())
            one.hide()
            #expect(two.shown?.id == "b")
        }

        @Test func eachThingIsCountedOncePerOpening() async {
            let ads = Ads([ad("a")])
            let model = model(ads, .watch, platform: .macos)
            model.wasSeen()
            await model.open(opening(.ar))
            model.wasSeen()
            model.wasSeen()
            model.wasOpened()
            model.wasOpened()
            await ads.waitForCounts(2)
            try? await Task.sleep(for: .milliseconds(50))
            #expect(
                Set(ads.counted.map(\.event)) == [.shown, .opened] && ads.counted.count == 2
                    && ads.counted.allSatisfy {
                        $0.creative == "a" && $0.surface == .watch && $0.platform == .macos && $0.language == "ar"
                    })
            clock.now += 300
            await model.open(opening(.ar))
            model.wasSeen()
            await ads.waitForCounts(3)
            #expect(ads.counted.count == 3)
        }

        @Test func halfOfTheCardIsSeen() {
            func part(_ y: CGFloat) -> Double { PageAdModel.visiblePart(of: card(at: y), in: screen) }
            #expect(part(300) == 1)
            #expect(part(725) == 0.5)
            #expect(part(726) < 0.5)
            #expect(part(-75) == 0.5)
            #expect(part(800) == 0 && part(900) == 0)
            #expect(PageAdModel.visiblePart(of: .zero, in: screen) == 0)
            #expect(PageAdModel.visiblePart(of: card(at: 0), in: .zero) == 0)
        }
    }

    @MainActor @Suite struct HiddenAdsTests {
        @Test func theNewest200StayOnTheDevice() throws {
            let name = "AUNAdsTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let hidden = HiddenAds(defaults: defaults)
            for number in 1...205 { hidden.hide("a\(number)") }
            hidden.hide("a100")
            let again = HiddenAds(defaults: defaults)
            #expect(again.ids == hidden.ids && again.ids.count == 200)
            #expect(again.ids.first == "a100" && again.ids[1] == "a205" && again.ids.last == "a6")
        }
    }

    @Suite struct AdDomainTests {
        private func shown(_ domain: String) -> String { AdCard.shownDomain(domain).filter { $0 != "\u{200B}" } }

        @Test func aLongDomainLosesItsBeginning() {
            #expect(shown("dalw.example") == "dalw.example")
            let thirty = String(repeating: "a", count: 22) + ".example"
            #expect(shown(thirty) == thirty)
            #expect(shown("b" + thirty) == "…" + thirty.dropFirst())
            #expect(shown("clean-water-for-villages.dalw.example") == "…ter-for-villages.dalw.example")
        }

        @Test func linesBreakBetweenItsParts() {
            #expect(AdCard.shownDomain("dalw-water.example") == "dalw-\u{200B}water.\u{200B}example")
        }
    }

    @Suite struct AboutAdTests {
        private func text(
            _ mode: FixtureAdsService.Mode, _ language: AppLanguage, _ platform: AdPlatform = .ios,
            to end: TimeInterval = 1_801_803_600
        ) -> AboutAd {
            var ad = FixtureAdsService.ad(mode, language: language)
            // January 5 to February 4, 2027 in New York.
            ad.startsAt = Date(timeIntervalSince1970: 1_799_125_200)
            ad.endsAt = Date(timeIntervalSince1970: end)
            return AboutAd(ad, platform: platform, L10n(language))
        }

        private func plain(_ text: String) -> String { text.filter { !("\u{2066}"..."\u{2069}").contains($0) } }

        @Test func itSaysWhoItIsFromAndWhoPaid() {
            #expect(plain(text(.sponsor, .en).from) == "Dalw Water Trust. It paid for this ad.")
            #expect(plain(text(.paidBy, .en).from) == "Dalw Water Trust. Paid for by Suqya Foundation.")
            #expect(plain(text(.own, .en).from) == "Dalw Water Trust. It is our own ad.")
            #expect(plain(text(.paidBy, .ar).from) == "أمانة دلو للمياه. والجهة التي دفعت ثمنه: مؤسسة سقيا.")
        }

        @Test func theLastDayIsTheDayBeforeItEnds() {
            #expect(
                text(.sponsor, .en).why
                    == "It is shown to everyone who uses Al Ummah Now on iPhone and iPad in English, from January 5 to February 4."
            )
            #expect(text(.sponsor, .en, .macos).why.contains("Al Ummah Now on Mac in English"))
            #expect(plain(text(.sponsor, .ar).why).contains("من ٥ يناير إلى ٤ فبراير."))
            // The years only where they differ.
            let long = text(.sponsor, .en, to: 1_833_339_600).why
            #expect(long.contains("January 5, 2027") && long.contains("February 4, 2028"))
        }

        @Test func itSaysWhatIsNotUsed() {
            #expect(plain(text(.sponsor, .en).unused).contains("Dalw Water Trust only gets totals"))
            #expect(text(.own, .en).unused.contains("We only count totals"))
            for mode in [FixtureAdsService.Mode.sponsor, .own] {
                let (english, arabic) = (text(mode, .en).unused, text(mode, .ar).unused)
                #expect(english.hasPrefix("Your account, your watch history, your searches and your location. "))
                #expect(arabic.hasPrefix("حسابك وسجل مشاهدتك وعمليات بحثك وموقعك. "))
            }
        }
    }
#endif
