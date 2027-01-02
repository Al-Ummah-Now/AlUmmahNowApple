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
