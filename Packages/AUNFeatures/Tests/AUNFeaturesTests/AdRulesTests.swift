#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import Foundation
    import Testing

    @testable import AUNFeatures

    /// Where and when a page may have an ad, and when it counts as seen.
    @MainActor @Suite struct AdRulesTests {
        private let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        private func card(at y: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: 400, height: 150) }

        @Test func aCardIsSeenOnlyWhenThePersonCanSeeIt() {
            func isSeen(_ y: CGFloat, isActive: Bool = true, isHidden: Bool = false) -> Bool {
                PageAdModel.isSeen(card(at: y), in: screen, isActive: isActive, isHidden: isHidden)
            }
            #expect(isSeen(300) && isSeen(725) && isSeen(-75))
            #expect(!isSeen(727) && !isSeen(-77))
            #expect(!isSeen(300, isActive: false))
            #expect(!isSeen(300, isHidden: true))
        }

        @Test func kidsModeAndAnUnknownPersonGetNone() {
            typealias Readiness = PageAdModel.Readiness
            #expect(Readiness.allowed.forPerson(isKnown: true, isKidsMode: false) == .allowed)
            #expect(Readiness.allowed.forPerson(isKnown: true, isKidsMode: true) == .refused)
            #expect(Readiness.allowed.forPerson(isKnown: false, isKidsMode: false) == .unknown)
            #expect(Readiness.refused.forPerson(isKnown: false, isKidsMode: false) == .refused)
            #expect(Readiness.noPage.forPerson(isKnown: true, isKidsMode: false) == .noPage)
        }

        @Test func onlyAVideoTheServerAllowsMayHaveOne() throws {
            var video = try #require(FixtureCatalogService.videos.first)
            video.adsAllowed = true
            #expect(WatchView.mayHaveAd(video, isBlocked: false, isKidsMode: false))
            #expect(!WatchView.mayHaveAd(video, isBlocked: true, isKidsMode: false))
            #expect(!WatchView.mayHaveAd(video, isBlocked: false, isKidsMode: true))
            video.adsAllowed = false
            #expect(!WatchView.mayHaveAd(video, isBlocked: false, isKidsMode: false))
        }

        @Test func upNextComesAfterTheAdItWaitsFor() {
            let videos = FixtureCatalogService.videos
            #expect(!WatchView.showsUpNext(videos, mayHaveAd: true, isHolding: true))
            #expect(WatchView.showsUpNext(videos, mayHaveAd: true, isHolding: false))
            #expect(WatchView.showsUpNext(videos, mayHaveAd: false, isHolding: true))
            #expect(!WatchView.showsUpNext([], mayHaveAd: false, isHolding: false))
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
            _ mode: FixtureAdsService.Mode, _ language: AppLanguage, _ platform: AdPlatform = .ios
        ) -> AboutAd {
            AboutAd(FixtureAdsService.ad(mode, language: language), platform: platform, L10n(language))
        }

        private func plain(_ text: String) -> String { text.filter { !("\u{2066}"..."\u{2069}").contains($0) } }

        @Test func itSaysWhoItIsFrom() {
            #expect(plain(text(.simple, .en).from) == "dalw.example")
            #expect(plain(text(.simple, .ar).from) == "dalw.example")
            #expect(plain(text(.paidBy, .en).from) == "dalw.example. Paid for by Suqya Foundation.")
            #expect(plain(text(.paidBy, .ar).from) == "dalw.example. والجهة التي دفعت ثمنه: مؤسسة سقيا.")
        }

        @Test func itSaysWhoSeesItAndNoDates() {
            #expect(text(.simple, .en).why == "It is shown to everyone who uses Al Ummah Now on iPhone and iPad in English.")
            #expect(text(.simple, .en, .macos).why == "It is shown to everyone who uses Al Ummah Now on Mac in English.")
            #expect(text(.simple, .ar).why.hasSuffix("على آيفون وآيباد بالعربية."))
            #expect(text(.simple, .ar, .macos).why.hasSuffix("على ماك بالعربية."))
        }

        @Test func itSaysWhatIsNotUsed() {
            let (english, arabic) = (text(.simple, .en).unused, text(.simple, .ar).unused)
            #expect(english.hasPrefix("Your account, your watch history, your searches and your location. "))
            #expect(plain(english).contains("dalw.example only gets totals"))
            #expect(arabic.hasPrefix("حسابك وسجل مشاهدتك وعمليات بحثك وموقعك. "))
        }
    }
#endif
