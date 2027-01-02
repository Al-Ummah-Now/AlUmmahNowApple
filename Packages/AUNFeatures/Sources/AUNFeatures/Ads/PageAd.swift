#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import Observation
    import SwiftUI

    #if os(iOS)
        import UIKit
    #else
        import AppKit
    #endif

    /// The ads hidden on this device: their ids, the newest 200. They are never sent.
    @MainActor
    final class HiddenAds {
        static let shared = HiddenAds()
        static let key = "AUNHiddenAds"
        static let most = 200

        private let defaults: UserDefaults?
        private(set) var ids: [String]
        /// The ad each place had last, so equal ones take turns. Forgotten when the app closes.
        fileprivate var last: [AdSurface: String] = [:]
        /// The pages that may show one of them: another window, or the page behind this one.
        private let pages = NSHashTable<PageAdModel>.weakObjects()

        /// Under fixtures nothing is kept, so one test's Hide is not the next one's.
        convenience init() {
            let isFixture = UserDefaults.standard.bool(forKey: "AUNUseFixtures")
            self.init(defaults: isFixture ? nil : .standard)
        }

        init(defaults: UserDefaults?) {
            self.defaults = defaults
            ids = defaults?.stringArray(forKey: Self.key) ?? []
        }

        func hide(_ id: String) {
            ids = Array(([id] + ids.filter { $0 != id }).prefix(Self.most))
            defaults?.set(ids, forKey: Self.key)
            for page in pages.allObjects { page.wasHidden(id) }
        }

        fileprivate func tell(_ page: PageAdModel) { pages.add(page) }
    }

    /// The one ad of a page opening: asked for after the page's content, and shown only where that moves nothing the person
    /// is looking at.
    @MainActor @Observable
    final class PageAdModel {
        /// What makes it another opening of the page: another language or account.
        struct Opening: Equatable {
            var language: AppLanguage
            /// The sign-in (`ViewerSubscriptionSession.generation`).
            var account: Int
        }

        /// Whether the page may have an ad now. Not part of the opening: a page that loads again is still the same one.
        enum Readiness: Equatable {
            /// The page's own content is not there: loading, or it failed.
            case noPage
            /// The page is there, but something the answer depends on is not known yet.
            case unknown
            /// Never an ad here.
            case refused
            case allowed

            /// What the page says, for this person.
            func forPerson(isKnown: Bool, isKidsMode: Bool) -> Readiness {
                if isKidsMode { return .refused }
                return self == .allowed && !isKnown ? .unknown : self
            }
        }

        /// Where the ad's place is, seen from the part of the page on the screen.
        enum Place { case above, inView, below }

        /// How long "Up next" waits for the ad that goes before it. Fixtures always answer, and a busy test machine can stand
        /// still for longer than the second.
        static let longestHold: Duration = UserDefaults.standard.bool(forKey: "AUNUseFixtures") ? .seconds(15) : .seconds(1)

        private(set) var shown: SponsorAd?
        /// The height a card left behind when it went while its place was in view: closing it would move the page.
        private(set) var space: CGFloat = 0
        /// "Up next" waits for the card before it, a second at most, so nothing moves. Only where ads are on for this person:
        /// a page without ads never waits.
        private(set) var isHolding: Bool

        let surface: AdSurface
        private let service: (any AdsServicing)?
        private let platform: AdPlatform?
        private let hidden: HiddenAds
        private let now: () -> Date
        private let random: () -> Double
        private let pause: (Duration) async throws -> Void

        @ObservationIgnored private var opening: Opening?
        @ObservationIgnored private var askedAt: Date?
        @ObservationIgnored private var waiting: SponsorAd?
        @ObservationIgnored private var asking: Task<Void, Never>?
        @ObservationIgnored private var isAsking = false
        @ObservationIgnored private var checking: Task<Bool?, Never>?
        @ObservationIgnored private var sent: Set<AdCount.Event> = []
        @ObservationIgnored private(set) var place: Place?
        @ObservationIgnored private var nothingUnder = false
        /// Another page stands in front of this one.
        @ObservationIgnored var isCovered = false { didSet { if isCovered { wasLeft = true } } }
        /// The person was on another page since this opening was last looked at.
        @ObservationIgnored private var wasLeft = false
        /// The app is not on the screen, also while its video plays on in a window of its own: nothing is asked for.
        @ObservationIgnored var isAway = false
        /// The card has been on the screen. Until then it is checked again: it can wait under the screen for long.
        @ObservationIgnored private var isDrawn = false
        @ObservationIgnored private var cardHeight: CGFloat = 0

        init(
            _ surface: AdSurface, service: (any AdsServicing)?, platform: AdPlatform? = .current, hidden: HiddenAds = .shared,
            now: @escaping () -> Date = Date.init, random: @escaping () -> Double = { .random(in: 0..<1) },
            pause: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        ) {
            self.surface = surface
            self.service = service
            self.platform = platform
            self.hidden = hidden
            self.now = now
            self.random = random
            self.pause = pause
            // Home's place is under what is on the screen, so nothing there waits.
            isHolding = surface == .watch && platform != nil && service?.mayHave(surface, hidden: Set(hidden.ids)) == true
        }

        /// Whether ads can come at all; without it the page has no place for one.
        var isOffered: Bool { service != nil && platform != nil }

        private func isFresh(_ moment: Date) -> Bool {
            let age = now().timeIntervalSince(moment)
            return age >= 0 && age < AdRules.freshFor
        }

        /// Whether the ad of the last answer may be drawn now. Not after another page heard "no ads", or the person left the
        /// app.
        private func isGood(_ ad: SponsorAd) -> Bool {
            askedAt.map(isFresh) == true && ad.isOpen(at: now()) && service?.wasOn == true
        }

        // MARK: Openings

        /// The page was opened, came back, or changed. Coming back soon is the same opening, with the same card. An answer
        /// older than 5 minutes ends it, but not under a card the person has seen and not left.
        func open(_ opening: Opening, _ readiness: Readiness = .allowed) async {
            guard !isAway else { return }
            switch readiness {
            case .noPage, .unknown:
                // Coming back, the video page loads again: the same opening, and its card waits.
                if let old = self.opening, old != opening { end() }
                if readiness == .noPage {
                    // Nothing of the page is on the screen, so an empty space has nothing to hold in place.
                    place = nil
                    space = 0
                }
                return
            case .refused:
                return end()
            case .allowed: break
            }
            if opening == self.opening {
                if isDrawn, !wasLeft { return await checkAgain(opening) }
                if isAsking || askedAt.map(isFresh) == true {
                    wasLeft = false
                    await asking?.value
                    return await checkAgain(opening)
                }
            }
            end()
            wasLeft = false
            self.opening = opening
            hidden.tell(self)
            guard isOffered else { return }
            if isHolding {
                Task {
                    try? await Task.sleep(for: Self.longestHold)
                    isHolding = false
                }
            }
            await start(opening).value
        }

        private func end() {
            asking?.cancel()
            isAsking = false
            opening = nil
            askedAt = nil
            waiting = nil
            sent = []
            withdraw()
        }

        /// The person may have become a paying member meanwhile: a clear no takes the card away even after it was seen, and its
        /// space stays. Without a clear answer the card stays.
        private func checkAgain(_ opening: Opening) async {
            guard isDrawn, let service else { return }
            let check = checking ?? Task { await service.check() }
            checking = check
            let isOn = await check.value
            checking = nil
            guard isOn == false, opening == self.opening, isDrawn else { return }
            askedAt = nil
            withdraw()
        }

        @discardableResult private func start(_ opening: Opening) -> Task<Void, Never> {
            isAsking = true
            let task = Task {
                await ask(opening)
                if !Task.isCancelled { isAsking = false }
            }
            asking = task
            return task
        }

        private func ask(_ opening: Opening) async {
            guard let service, let platform else { return }
            let isOn = await service.isOn()
            guard !Task.isCancelled else { return }
            guard isOn else { return finish(opening, nil) }
            askedAt = now()
            let ads = await service.ads(surface, platform: platform, language: opening.language)
            guard !Task.isCancelled else { return }
            let ad = AdRules.pick(
                from: ads, hidden: Set(hidden.ids), now: now(), after: hidden.last[surface], random: random)
            if let ad { hidden.last[surface] = ad.id }
            finish(opening, ad)
        }

        private func finish(_ opening: Opening, _ found: SponsorAd?) {
            guard opening == self.opening else { return }
            waiting = found
            settle()
            isHolding = false
        }

        // MARK: The place

        /// `card` is the place on the screen, `viewport` the part of the page that shows.
        func moved(card: CGRect, viewport: CGRect) {
            if viewport.height <= 0 {
                place = .inView
            } else if card.minY >= viewport.maxY {
                place = .below
            } else {
                place = card.maxY <= viewport.minY ? .above : .inView
            }
            if shown != nil { cardHeight = card.height }
            // A screen ahead, so another card can be there before the person is.
            let isNear = viewport.height > 0 && card.minY < viewport.maxY + viewport.height
            if let shown, !isDrawn, isNear {
                guard isGood(shown) else {
                    withdraw()
                    return askAgain()
                }
                isDrawn = place == .inView
            }
            settle()
        }

        /// The page ends with the ad's place, so a card there moves nothing.
        func setNothingUnder(_ isLast: Bool) {
            guard isLast != nothingUnder else { return }
            nothingUnder = isLast
            settle()
        }

        /// Nothing the person sees moves when a card comes or goes. A place not laid out yet is further down a lazy page.
        private var isFree: Bool { place == nil || place == .below || nothingUnder || isHolding }

        private func settle() {
            if let waiting, isFree || space > 0 {
                self.waiting = nil
                guard isGood(waiting) else { return askAgain() }
                shown = waiting
            } else if space > 0, isFree {
                space = 0
            }
        }

        /// The answer was too old, or the ad over, before anyone saw the card.
        private func askAgain() {
            askedAt = nil
            // `open` asks when the app is back.
            guard let opening, !isAway else { return }
            start(opening)
        }

        private func withdraw() {
            guard shown != nil else { return }
            space = isFree || isCovered ? 0 : max(space, cardHeight)
            shown = nil
            isDrawn = false
        }

        // MARK: What the person does

        /// The space closes at once: the person asked for it.
        func hide() {
            guard let shown else { return }
            self.shown = nil
            isDrawn = false
            waiting = nil
            space = 0
            hidden.hide(shown.id)
        }

        /// Hidden on any page, an ad goes from all of them. Here nobody asked for it, so nothing on the screen moves.
        fileprivate func wasHidden(_ id: String) {
            if waiting?.id == id { waiting = nil }
            if shown?.id == id { withdraw() }
        }

        /// Counted once half of the card has been on the screen for a second without a break: the task ends when it leaves.
        func look(isSeen: Bool) async {
            guard isSeen, (try? await pause(AdRules.shownFor)) != nil, !Task.isCancelled else { return }
            wasSeen()
        }

        func wasSeen() { count(.shown) }

        /// The sponsor's page, letter for letter as the address was sent.
        func openLink(_ open: (URL) -> Void) {
            guard let shown else { return }
            count(.opened)
            open(shown.link)
        }

        /// Each once per opening, sent and forgotten.
        private func count(_ event: AdCount.Event) {
            guard let shown, let service, let platform, let opening, sent.insert(event).inserted else { return }
            let message = AdCount(
                creative: shown.id, surface: surface, platform: platform, language: opening.language, event: event)
            Self.inBackground { await service.count(message) }
        }

        /// The link leaves the app, which would stop the message on its way.
        private static func inBackground(_ work: @escaping @Sendable () async -> Void) {
            #if os(iOS)
                let application = UIApplication.shared
                let id = application.beginBackgroundTask()
                Task {
                    await work()
                    application.endBackgroundTask(id)
                }
            #else
                Task { await work() }
            #endif
        }

        /// Whether the person can see enough of the card. `isHidden`: something stands over the whole page.
        nonisolated static func isSeen(_ card: CGRect, in viewport: CGRect, isActive: Bool, isHidden: Bool) -> Bool {
            isActive && !isHidden && visiblePart(of: card, in: viewport) >= AdRules.shownPart
        }

        /// The part of `card` inside `viewport`, 0 to 1.
        nonisolated static func visiblePart(of card: CGRect, in viewport: CGRect) -> Double {
            guard card.width > 0, card.height > 0 else { return 0 }
            let seen = card.intersection(viewport)
            return seen.isNull ? 0 : (seen.width * seen.height) / (card.width * card.height)
        }
    }

    // MARK: - In a page

    extension View {
        /// On the scrolling page an ad is in: when to ask, and whether something stands over the page (the full-screen player).
        func pageAd(_ model: PageAdModel, _ readiness: PageAdModel.Readiness, isHidden: Bool = false) -> some View {
            modifier(PageAdModifier(model: model, page: readiness, isHidden: isHidden))
        }
    }

    extension EnvironmentValues {
        /// The part of the window the page around an ad scrolls in.
        @Entry fileprivate var adViewport = CGRect.zero
        /// Something stands over the whole page.
        @Entry fileprivate var isAdHidden = false
    }

    private struct PageAdModifier: ViewModifier {
        @Environment(\.l10n) private var l10n
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.viewerSubscriptionSession) private var session
        @Environment(\.isKidsMode) private var isKidsMode
        /// A window wholly behind others, or minimised, still counts as active on a Mac.
        @State private var isWindowHidden = false
        let model: PageAdModel
        let page: PageAdModel.Readiness
        let isHidden: Bool

        private struct Now: Equatable {
            let opening: PageAdModel.Opening
            let readiness: PageAdModel.Readiness
        }

        private var now: Now {
            .init(
                opening: .init(language: l10n.language, account: session.generation),
                readiness: page.forPerson(isKnown: !session.loading, isKidsMode: isKidsMode))
        }

        func body(content: Content) -> some View {
            content
                .environment(\.isAdHidden, isHidden || isWindowHidden)
                #if os(macOS)
                    .background { WindowWatcher { isWindowHidden = $0 } }
                #endif
                // Also each time the page comes back.
                .task(id: now) {
                    model.isAway = scenePhase == .background
                    await model.open(now.opening, now.readiness)
                }
                .onAppear { model.isCovered = false }
                .onDisappear { model.isCovered = true }
                .onChange(of: scenePhase) { old, phase in
                    model.isAway = phase == .background
                    if phase == .active || old == .background {
                        Task { await model.open(now.opening, now.readiness) }
                    }
                }
        }
    }

    #if os(macOS)
        /// Says when nothing of the window is on the screen, and when something is again.
        private struct WindowWatcher: NSViewRepresentable {
            let changed: @MainActor (Bool) -> Void

            func makeNSView(context: Context) -> Watcher { Watcher(changed) }
            func updateNSView(_ view: Watcher, context: Context) {}

            final class Watcher: NSView {
                private let changed: @MainActor (Bool) -> Void

                init(_ changed: @escaping @MainActor (Bool) -> Void) {
                    self.changed = changed
                    super.init(frame: .zero)
                }

                @available(*, unavailable) required init?(coder: NSCoder) { nil }

                override func viewDidMoveToWindow() {
                    super.viewDidMoveToWindow()
                    let center = NotificationCenter.default
                    center.removeObserver(self)
                    guard let window else { return }
                    center.addObserver(
                        self, selector: #selector(look), name: NSWindow.didChangeOcclusionStateNotification, object: window)
                }

                @objc private func look() {
                    guard let window else { return }
                    changed(!window.occlusionState.contains(.visible))
                }
            }
        }
    #endif

    /// The scrolling part of a page with a place for an ad in it.
    struct AdScrollArea<Content: View>: View {
        @State private var viewport = CGRect.zero
        @ViewBuilder let content: Content

        var body: some View {
            content
                .environment(\.adViewport, viewport)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: {
                    viewport = $0
                }
        }
    }

    /// The ad's place: the card, or nothing at all.
    struct AdPlace: View {
        @Environment(\.adViewport) private var viewport
        @Environment(\.isAdHidden) private var isHidden
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.openURL) private var openURL
        @State private var frame = CGRect.zero
        let model: PageAdModel
        let layout: AdCard.Layout
        let webBaseURL: URL
        /// The gap before the card; without a card there is none.
        var gapAbove: CGFloat = 0
        var gapBelow: CGFloat = 0
        var sides: CGFloat = 0
        /// Moves VoiceOver to the page's own content: after Hide the card it was on is gone.
        let focusContent: () -> Void

        private var isSeen: Bool {
            model.shown != nil
                && PageAdModel.isSeen(frame, in: viewport, isActive: scenePhase == .active, isHidden: isHidden)
        }

        var body: some View {
            VStack(spacing: 0) {
                if let ad = model.shown {
                    AdCard(ad: ad, layout: layout, surface: model.surface, webBaseURL: webBaseURL) {
                        model.openLink { openURL($0) }
                    } hide: {
                        model.hide()
                        focusContent()
                    }
                    .id(ad.id)
                    .frame(minHeight: model.space > 0 ? model.space : nil, alignment: .top)
                    .measured { move(to: $0) }
                    .padding(.top, gapAbove)
                    .padding(.bottom, gapBelow)
                    .padding(.horizontal, sides)
                } else {
                    Color.clear
                        .frame(height: model.space)
                        .measured { move(to: $0) }
                        .padding(.top, model.space > 0 ? gapAbove : 0)
                        .padding(.bottom, model.space > 0 ? gapBelow : 0)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: viewport) { _, viewport in model.moved(card: frame, viewport: viewport) }
            .task(id: isSeen) { await model.look(isSeen: isSeen) }
        }

        private func move(to frame: CGRect) {
            self.frame = frame
            model.moved(card: frame, viewport: viewport)
        }
    }

    extension AccessibilityFocusState<Bool> {
        /// Once the menu or the sheet that hid the ad has closed: it gives the focus back first.
        @MainActor func takeAfterHide() {
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                wrappedValue = true
            }
        }
    }

    extension View {
        fileprivate func measured(_ action: @escaping (CGRect) -> Void) -> some View {
            onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                action($0)
            }
        }
    }
#endif
