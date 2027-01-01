#if os(tvOS)
    import AUNCoreBridge
    import AUNDesign
    import AUNPlayer
    import CoreImage
    import CoreImage.CIFilterBuiltins
    import SwiftUI
    import UIKit

    /// Apple TV shell: focus-driven, no touch affordances.
    public struct ViewerRootView: View {
        @Environment(\.scenePhase) private var scenePhase
        @State private var path: [ViewerDestination] = []
        @Environment(\.l10n) private var l10n
        @State private var session = ViewerSubscriptionSession(loading: true)
        @State private var features = UserFeatures.none
        @State private var tab = ViewerBootstrap.reviewDestination
        /// One more each time Shorts is chosen: it starts at the newest.
        @State private var shortsVisit = 0
        private let core: CoreBridge

        /// An account that could not be read is no sign-out: its blocks stay, and it is read again when the app comes back.
        private func readAccount() async {
            do {
                let id = try await core.auth.currentUserID()
                session = ViewerSubscriptionSession(viewerID: id)
                await ViewerBlockStore.shared.follow(core.viewerBlocks, account: id)
            } catch {
                if Task.isCancelled { return }
                AUNLog.network.error("The viewer could not be read: \(String(describing: error), privacy: .public)")
                session = ViewerSubscriptionSession(viewerID: nil)
            }
            await ViewerOwnershipStore.shared.load(core: core, userID: session.viewerID)
        }

        private func select(_ id: String) {
            if id == ViewerSection.shorts.id { shortsVisit += 1 }
            tab = id
        }

        public init(core: CoreBridge, initial: ViewerDestination? = .launch()) {
            self.core = core
            _path = State(initialValue: initial.map { [$0] } ?? [])
        }

        public var body: some View {
            NavigationStack(path: $path) {
                TabView(selection: Binding(get: { tab }, set: { select($0) })) {
                    TVHomeView(core: core) { path.append($0) }
                        .tabItem { Label(l10n("home.title"), systemImage: "house") }.tag("home")
                    if let service = core.catalog as? any ShortsServing {
                        ViewerShortsView(
                            service: service, catalog: core.catalog, environment: core.environment,
                            openVideo: { path.append(.video($0)) }
                        )
                        .id(shortsVisit)
                        .tabItem {
                            Label {
                                Text(l10n(ViewerSection.shorts.key))
                            } icon: {
                                FanousIcon.image(ViewerSection.shorts.icon)
                            }
                        }
                        .tag("shorts")
                    }
                    if let service = core.catalog as? any ViewerExploring {
                        ViewerExploreView(live: core.live, openLive: { path.append(.live($0)) }, service: service) {
                            path.append(.video($0))
                        }
                        .tabItem { Label(l10n("viewer.explore.title"), systemImage: "safari") }.tag("explore")
                    }
                    if let search = core.catalog as? any ViewerSearching {
                        ViewerSearchView(service: search, environment: core.environment) { path.append(.video($0)) }
                            .tabItem { Label(l10n("viewer.search.title"), systemImage: "magnifyingglass") }.tag("search")
                    }
                    ViewerMoreView(core: core, signedIn: session.viewerID != nil, features: features, open: { path.append($0) })
                        .tabItem { Label(l10n("viewer.more.title"), systemImage: "ellipsis") }.tag("more")
                }
                .navigationDestination(for: ViewerDestination.self) { destination in
                    switch destination {
                    case .video(let id):
                        TVWatchView(videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL) { video in
                            if !path.isEmpty { path.removeLast() }
                            path.append(.short(ShortsQueue(video)))
                        }
                    case .live(let id): TVLiveWatchView(streamID: id, core: core)
                    case .channel(let id): ViewerChannelScreen(id: id, core: core) { path.append(.video($0)) }
                    case .channelPosts(let id): ViewerChannelScreen(id: id, core: core) { path.append(.video($0)) }
                    // Apple TV lists no notifications and opens no links, so nothing leads to a post by its id.
                    case .liveList, .library, .post, .explore, .search, .subscriptions: EmptyView()
                    case .short(let queue):
                        if let service = core.catalog as? any ShortsServing {
                            ViewerShortsView(
                                service: service, catalog: core.catalog, environment: core.environment, queue: queue,
                                openVideo: { path.append(.video($0)) })
                        }
                    case .shortsList:
                        if let service = core.catalog as? any ShortsServing {
                            ShortsListView(service: service)
                        }
                    }
                }
            }
            .overlay(alignment: .bottom) { TVBlockNotice() }
            .environment(\.viewerSubscriptionSession, session)
            .environment(\.openViewerDestination, OpenViewerDestination { path.append($0) })
            .environment(\.channelLive, core.live)
            .environment(\.viewerSubscriptions, .init(core))
            .task { await core.telemetry.flush() }
            .task(id: scenePhase == .active) {
                if session.viewerID == nil { await readAccount() }
            }
            .task { features = (try? await core.events.viewerFeatures()) ?? .none }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { core.telemetry.persist() }
                if phase == .active { Task { await core.telemetry.flush() } }
            }
        }
    }

    /// Why a block was not kept, for a few seconds: a remote has nothing to dismiss it with.
    private struct TVBlockNotice: View {
        @Environment(\.l10n) private var l10n

        var body: some View {
            ZStack {
                if let notice = ViewerBlockStore.shared.notice {
                    Text(l10n(notice)).font(.body).foregroundStyle(Fanous.textPrimary)
                        .multilineTextAlignment(.center)
                        .padding(32)
                        .fanousMaterial(.raised) { .rounded($0.md) }
                        .frame(maxWidth: 1_100)
                        .padding(40)
                        .accessibilityIdentifier("action-notice")
                        .task(id: notice) {
                            AccessibilityNotification.Announcement(l10n(notice)).post()
                            try? await Task.sleep(for: .seconds(8))
                            if !Task.isCancelled { ViewerBlockStore.shared.notice = nil }
                        }
                }
            }
        }
    }

    struct TVHomeView: View {
        @Environment(\.l10n) private var l10n
        @FocusState private var heroFocused: Bool
        @State private var model: HomeViewModel
        @State private var live: LiveListModel
        @State private var shorts: ShortsRowModel
        let telemetry: any TelemetryServicing
        let open: (ViewerDestination) -> Void

        init(core: CoreBridge, open: @escaping (ViewerDestination) -> Void) {
            _model = State(initialValue: HomeViewModel(catalog: core.catalog))
            _live = State(initialValue: LiveListModel(live: core.live))
            _shorts = State(initialValue: ShortsRowModel(catalog: core.catalog))
            self.telemetry = core.telemetry
            self.open = open
        }

        var body: some View {
            ZStack {
                Rectangle().fill(Fanous.background).ignoresSafeArea()
                switch model.state {
                case .loading:
                    ProgressView(l10n("common.loading"))
                case .failed:
                    ErrorStateView { Task { await model.load(language: l10n.language) } }
                case .loaded(let rails) where rails.isEmpty:
                    Text(l10n("home.empty")).foregroundStyle(Fanous.textSecondary)
                case .loaded(let rails):
                    content(rails)
                }
            }
            .task(id: l10n.language) { await model.load(language: l10n.language) }
            .task { await live.load() }
            .task { await shorts.keepFresh() }
        }

        private var shortsRow: some View {
            ShortsRow(state: shorts.shown(.shared), open: { open(.short($0)) }, seeAll: { open(.shortsList) })
        }

        private func content(_ rails: [HomeRail]) -> some View {
            // The whole first row stays above the Shorts: here a row is one line that scrolls sideways.
            let place = ShortsPlacement(rails: rails, columns: .max)
            return ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    if let hero = rails.first?.videos.first {
                        TVHero(video: hero) { open(ViewerDestination(hero)) }
                            .focused($heroFocused)
                            .onAppear { heroFocused = true }
                    }
                    if !live.isEmpty { liveRail }
                    if place == nil { shortsRow }
                    ForEach(rails) { rail in
                        VStack(alignment: .leading, spacing: 20) {
                            RailHeader(rail: rail)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 32) {
                                    ForEach(rails.cards(of: rail)) { video in
                                        Button {
                                            open(ViewerDestination(video))
                                        } label: {
                                            VideoCardContent(video: video).padding(12)
                                                .containerRelativeFrame(.horizontal, count: 4, spacing: 32)
                                        }
                                        .buttonStyle(.card)
                                        .accessibilityIdentifier("video-card-\(rail.id)-\(video.id)")
                                    }
                                }
                                .scrollTargetLayout()
                                .padding(.vertical, 24)
                            }
                            .scrollTargetBehavior(.viewAligned)
                        }
                        .padding(.bottom, 28)
                        if rail.id == place?.railID { shortsRow }
                    }
                    TVSettingsRow(telemetry: telemetry)
                }
                .padding(.horizontal, 60)
            }
        }

        private var liveRail: some View {
            VStack(alignment: .leading, spacing: 20) {
                Text(l10n("live.title")).fanousFont(.tvHero).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 40) {
                        ForEach(live.onAir + live.coming) { stream in
                            Button {
                                open(.live(stream.id))
                            } label: {
                                LiveCardContent(stream: stream).frame(width: 500).padding(12)
                            }
                            .buttonStyle(.card)
                            .accessibilityIdentifier("live-card-\(stream.id)")
                        }
                    }
                    .padding(.vertical, 24)
                }
                .scrollClipDisabled()
            }
        }
    }

    struct TVHero: View {
        @Environment(\.l10n) private var l10n
        let video: Video
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 40) {
                    ThumbnailImage(url: video.thumbnailURL).frame(width: 560).clipShape(RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 12) {
                        Text(video.displayTitle(l10n.language)).font(.title2.weight(.bold)).foregroundStyle(Fanous.textPrimary)
                        VStack(alignment: .leading, spacing: 0) {
                            let credits = video.credits(l10n.language)
                            if !credits.isEmpty {
                                CardCredit(channels: credits)
                            } else if let channel = video.displayChannelName(l10n.language), !channel.isEmpty {
                                Text(DisplayFormat.meta([channel], l10n.language))
                            }
                            VideoStatsText(video: video)
                        }
                        .font(.callout).foregroundStyle(Fanous.textSecondary).lineLimit(1)
                        Text(video.displayDescription(l10n.language)).foregroundStyle(Fanous.textSecondary).lineLimit(3)
                    }
                    Spacer(minLength: 0)
                }
                .padding(24)
            }
            .buttonStyle(.card)
            .accessibilityIdentifier("hero")
        }
    }

    struct TVSettingsRow: View {
        @Environment(AppSettings.self) private var settings
        @Environment(\.l10n) private var l10n
        var telemetry: any TelemetryServicing = NullTelemetryService.shared

        /// A plain string: a literal in `Button` isolates each part, which leaves the line without a direction of its
        /// own and puts the value before the name in Arabic.
        private static func title(_ name: String, _ value: String) -> String { "\(name): \(value)" }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 24) {
                    Button(
                        Self.title(
                            l10n("common.language"),
                            settings.languageChoice.title(device: settings.deviceLanguage, l10n))
                    ) {
                        let all = LanguageChoice.allCases
                        let next = ((all.firstIndex(of: settings.languageChoice) ?? 0) + 1) % all.count
                        settings.languageChoice = all[next]
                    }
                    .accessibilityIdentifier("language-toggle")
                    Button(Self.title(l10n("common.theme"), l10n("theme.\(settings.theme.rawValue)"))) {
                        let all = AppTheme.allCases
                        let next = ((all.firstIndex(of: settings.theme) ?? 0) + 1) % all.count
                        settings.theme = all[next]
                    }
                    Button(
                        Self.title(
                            l10n("diagnostics.toggle"),
                            l10n(settings.telemetryEnabled ? "diagnostics.on" : "diagnostics.off"))
                    ) {
                        if settings.telemetryEnabled {
                            _ = telemetry.setConsent(.off)
                            settings.telemetryEnabled = false
                        } else if telemetry.setConsent(.full) {
                            settings.telemetryEnabled = true
                        } else {
                            settings.telemetryEnabled = false
                        }
                    }
                    .accessibilityIdentifier("diagnostics-toggle")
                }
                Text(l10n("diagnostics.description"))
                    .foregroundStyle(Fanous.textSecondary)
                    .frame(maxWidth: 1040, alignment: .leading)
            }
            .padding(.bottom, 40)
        }
    }

    /// Full-screen playback; the system transport bar holds quality, speed and subtitles.
    struct TVWatchView: View {
        @Environment(\.l10n) private var l10n
        @State private var model: WatchViewModel
        @State private var credits: CreditedChannelsModel?
        @State private var showingChannels = false
        private let webBaseURL: URL
        private let catalog: any CatalogServicing
        private let openShort: ((Video) -> Void)?

        /// `openShort` takes this page's place with the tall player when its video is a Short.
        init(videoID: String, catalog: any CatalogServicing, webBaseURL: URL, openShort: ((Video) -> Void)? = nil) {
            self.openShort = openShort
            self.catalog = catalog
            _model = State(initialValue: WatchViewModel(videoID: videoID, catalog: catalog))
            self.webBaseURL = webBaseURL
        }

        /// The credit's button in the player's own bar: the one place there that the remote reaches.
        private var credit: PlayerCredit? {
            credits.map { credits in
                PlayerCredit(title: CreditText.line(credits.channels.map(\.name), l10n)) { showingChannels = true }
            }
        }

        private func report(_ id: String) {
            model.report(.video(id: id, language: l10n.language.rawValue, webBaseURL: webBaseURL))
        }

        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()
                switch model.state {
                case .loading:
                    ProgressView(l10n("common.loading"))
                case .failed:
                    ErrorStateView { Task { await model.load(language: l10n.language, openShort: openShort) } }
                case .loaded(let content):
                    Group {
                        if content.video.isPlayable {
                            PlayerSurface(controller: model.player) { report(content.video.id) }
                                .credit(credit)
                                .ignoresSafeArea()
                                .accessibilityIdentifier("player")
                        } else {
                            VStack(spacing: 24) {
                                Text(l10n("watch.notReady")).foregroundStyle(Fanous.textPrimary)
                                    .accessibilityIdentifier("watch-not-ready")
                                if let credits { TVCreditButton(model: credits, showing: $showingChannels) }
                                Button {
                                    report(content.video.id)
                                } label: {
                                    Label(l10n("safety.report.video"), systemImage: "flag").font(.callout.weight(.semibold))
                                }
                                .buttonStyle(FanousButtonStyle(.secondary))
                                .accessibilityIdentifier("tv-report-video")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fullScreenCover(
                        item: Binding(get: { model.reportRequest }, set: { if $0 == nil { model.reportClosed() } })
                    ) { request in
                        TVReportPage(request: request) { model.reportClosed() }
                    }
                    .fullScreenCover(isPresented: $showingChannels) {
                        if let credits { TVCreditedChannelsPanel(model: credits).presentationBackground(.clear) }
                    }
                }
            }
            .task(id: l10n.language) {
                await model.load(language: l10n.language, openShort: openShort)
                guard case .loaded(let content) = model.state else { return }
                let channels = content.video.credits(l10n.language)
                credits =
                    channels.isEmpty
                    ? nil
                    : CreditedChannelsModel(
                        channels: channels, item: .video(content.video.id), namesOnly: content.video.madeForKids,
                        service: catalog as? any ViewerCollectionsServing)
            }
            .onDisappear { model.player.stop() }
        }
    }

    /// Where to report on Apple TV: a scannable QR code on a quiet-zone pad, and the address beside it. Full screen, with
    /// room for the longest address (a chat message's) in either language.
    struct TVReportPage: View {
        @Environment(\.l10n) private var l10n
        let request: ViewerReportRequest
        let dismiss: () -> Void

        var body: some View {
            HStack(alignment: .center, spacing: 90) {
                if let qr = Self.qrImage(for: request.url.absoluteString) {
                    Image(uiImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 420, height: 420)
                        .padding(24)
                        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white))
                        .accessibilityLabel(l10n("safety.report.qrLabel"))
                        .accessibilityIdentifier("tv-report-qr")
                }
                VStack(alignment: .leading, spacing: 36) {
                    Text(l10n(request.titleKey))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("tv-report-title")
                    Text(l10n(request.bodyKey))
                        .font(.body)
                        .foregroundStyle(Fanous.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tv-report-body")
                    // On its own and left to right: an address among Arabic words wraps in a confusing order
                    Text(verbatim: request.url.absoluteString)
                        .font(.callout)
                        .foregroundStyle(Fanous.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityIdentifier("tv-report-address")
                    Button(action: dismiss) { Text(l10n("common.dismiss")).font(.callout.weight(.semibold)) }
                        .buttonStyle(FanousButtonStyle(.primary, textRole: .tvBody))
                        .accessibilityIdentifier("tv-report-dismiss")
                }
                .frame(maxWidth: 1000, alignment: .leading)
            }
            .padding(80)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { FanousSurfaceKind(kind: .page, shape: .rect).ignoresSafeArea() }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            // The remote's Back closes it, as Dismiss does
            .onExitCommand(perform: dismiss)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tv-report-sheet")
        }

        static func qrImage(for text: String) -> UIImage? {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(text.utf8)
            filter.correctionLevel = "M"
            guard let output = filter.outputImage else { return nil }
            let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
            let context = CIContext()
            guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
            return UIImage(cgImage: cg)
        }
    }
#endif
