#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import Foundation
    import Testing

    @testable import AUNFeatures

    /// Answers with the ads it was given and keeps what was counted.
    private final class Ads: AdsServicing, @unchecked Sendable {
        private let lock = NSLock()
        private var on: Bool?
        private var checks = 0
        private var held: [SponsorAd]
        private var asks: [String] = []
        private var messages: [AdCount] = []
        /// What happens while the server thinks.
        var meanwhile: (@Sendable () async -> Void)?
        /// The same for whether this person gets ads.
        var meanwhileChecking: (@Sendable () async -> Void)?

        init(on: Bool = true, _ ads: [SponsorAd]) {
            self.on = on
            held = ads
        }

        var asked: [String] { lock.withLock { asks } }
        var counted: [AdCount] { lock.withLock { messages } }
        func answer(_ ads: [SponsorAd]) { lock.withLock { held = ads } }

        /// Nil: an answer nobody can read.
        func turn(_ isOn: Bool?) { lock.withLock { on = isOn } }
        var checked: Int { lock.withLock { checks } }

        var wasOn: Bool { lock.withLock { on ?? false } }
        func mayHave(_ surface: AdSurface, hidden: Set<String>) -> Bool {
            lock.withLock { on == true && held.contains { !hidden.contains($0.id) } }
        }
        func check() async -> Bool? {
            lock.withLock { checks += 1 }
            await meanwhileChecking?()
            return lock.withLock { on }
        }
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

        private func opening(_ language: AppLanguage = .en, account: Int = 0) -> PageAdModel.Opening {
            .init(language: language, account: account)
        }

        /// A video page the person comes back to: it is shown as it was, loads again, and is there.
        private func comeBack(to model: PageAdModel, after seconds: TimeInterval = 10) async {
            model.isCovered = true
            clock.now += seconds
            model.isCovered = false
            for readiness in [PageAdModel.Readiness.allowed, .noPage, .allowed] { await model.open(opening(), readiness) }
        }

        @Test func aPageFurtherDownGetsItsCard() async {
            let ads = Ads([ad("a")])
            let model = model(ads)
            await model.open(opening(.ar))
            #expect(model.shown?.id == "a")
            #expect(ads.asked == ["home ios ar"])
        }

        @Test func equalAdsTakeTurnsOnEachPage() async {
            let ads = Ads([ad("a"), ad("b")])
            for surface in [AdSurface.home, .watch] {
                var turns: [String?] = []
                for _ in 0..<4 {
                    let model = model(ads, surface)
                    await model.open(opening())
                    turns.append(model.shown?.id)
                }
                #expect(turns == ["a", "b", "a", "b"])
            }
        }

        @Test func everyReasonForNoCard() async {
            for (why, service, platform, readiness) in [
                ("no service", nil, AdPlatform.ios, .allowed), ("no platform", Ads([ad("a")]), nil, .allowed),
                ("switched off", Ads(on: false, [ad("a")]), .ios, .allowed), ("no page", Ads([ad("a")]), .ios, .noPage),
                ("not known yet", Ads([ad("a")]), .ios, .unknown), ("not allowed", Ads([ad("a")]), .ios, .refused),
                ("nothing to show", Ads([]), .ios, .allowed),
            ] as [(String, Ads?, AdPlatform?, PageAdModel.Readiness)] {
                let model = model(service, platform: platform)
                await model.open(opening(), readiness)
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
            #expect(PageAdModel.longestHold == .seconds(1))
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
            await model.open(opening(.ar, account: 1), .refused)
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

        /// The video page loads anew each time it comes back.
        @Test func aPageThatLoadsAgainIsTheSameOpening() async {
            for second in [[ad("b")], []] {
                let ads = Ads([ad("a")])
                let model = model(ads, .watch)
                await model.open(opening())
                model.moved(card: card(at: 300), viewport: screen)
                model.wasSeen()
                ads.answer(second)
                await comeBack(to: model)
                model.moved(card: card(at: 300), viewport: screen)
                model.wasSeen()
                await ads.waitForCounts(1)
                try? await Task.sleep(for: .milliseconds(50))
                #expect(model.shown?.id == "a" && model.space == 0)
                #expect(ads.asked.count == 1 && ads.counted.count == 1)
            }
        }

        @Test func comingBackMuchLaterWithoutAnAdLeavesNoEmptySpace() async {
            let ads = Ads([ad("a")])
            let model = model(ads, .watch)
            await model.open(opening())
            model.moved(card: card(at: 300), viewport: screen)
            ads.answer([])
            await comeBack(to: model, after: 400)
            #expect(model.shown == nil && model.space == 0 && ads.asked.count == 2)
        }

        /// The page is there again before either answer: each is asked for once all the same.
        @Test func aPageThatLoadsWhileItAsksAsksOnce() async {
            for isChecking in [true, false] {
                let ads = Ads([ad("a")])
                let wait: @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(300)) }
                if isChecking { ads.meanwhileChecking = wait } else { ads.meanwhile = wait }
                let model = model(ads, .watch)
                let first = Task { await model.open(opening()) }
                for _ in 0..<200 where (isChecking ? ads.checked : ads.asked.count) == 0 {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                await model.open(opening(), .noPage)
                await model.open(opening())
                await first.value
                #expect(model.shown?.id == "a")
                #expect(ads.checked == 1 && ads.asked.count == 1, "\(isChecking)")
            }
        }

        @Test func anotherAccountWhileThePageLoadsTakesTheCard() async {
            for readiness in [PageAdModel.Readiness.noPage, .unknown] {
                let ads = Ads([ad("a")])
                let model = model(ads, .watch)
                await model.open(opening())
                await model.open(opening(account: 1), readiness)
                #expect(model.shown == nil && ads.asked.count == 1)
            }
        }

        /// Became a paying member on the website, and came back.
        @Test func aClearNoTakesACardThatWasSeenAndKeepsItsSpace() async {
            for leavesPage in [false, true] {
                for (answer, stays) in [(false, false), (nil, true), (true, true)] as [(Bool?, Bool)] {
                    let ads = Ads([ad("a")])
                    let model = model(ads)
                    await model.open(opening())
                    model.moved(card: card(at: 300), viewport: screen)
                    ads.turn(answer)
                    if leavesPage { model.isCovered = true }
                    clock.now += 60
                    model.isCovered = false
                    await model.open(opening())
                    #expect((model.shown != nil) == stays, "\(String(describing: answer))")
                    #expect(model.space == (stays ? 0 : 150))
                    #expect(ads.checked == 2 && ads.asked.count == 1)
                }
            }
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
            var opened: [URL] = []
            model.openLink { opened.append($0) }
            model.openLink { opened.append($0) }
            #expect(opened == [ad("a").link, ad("a").link])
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

        /// The view ends the task when less than half of the card shows.
        @Test func onlyAWholeSecondCounts() async {
            let ads = Ads([ad("a")])
            var waits: [Duration] = []
            var lasts = false
            let model = PageAdModel(.home, service: ads, platform: .ios, hidden: hidden, random: { 0 }) {
                waits.append($0)
                if !lasts { throw CancellationError() }
            }
            await model.open(opening())
            await model.look(isSeen: true)
            lasts = true
            await model.look(isSeen: false)
            try? await Task.sleep(for: .milliseconds(50))
            #expect(ads.counted.isEmpty && waits == [.seconds(1)])
            await model.look(isSeen: true)
            await ads.waitForCounts(1)
            #expect(ads.counted.map(\.event) == [.shown])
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
#endif
