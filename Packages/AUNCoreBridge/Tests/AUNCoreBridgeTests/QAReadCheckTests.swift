import Foundation
import Testing

@testable import AUNCoreBridge

/// Every read of the viewer, Studio and Admin apps, asked of the QA sites through the apps' own services, as the seeded
/// accounts. It fails when an answer, or one row of it, cannot be read, and when a list the seed fills comes back empty.
/// Reads only. It runs where CI signs in to QA (`scripts/qa_read_check.py`), never on a pull request; there
/// `scripts/test_qa_reads.py` checks that each read of the services is named here.
///
/// The repository is public: what it prints is the names of calls, types and fields, never a value from an answer.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AUN_QA_CREATOR_TOKEN"] != nil))
struct QAReadCheckTests {
    private static let qa = AppEnvironment.qa
    private static let videosProbe = "QA"
    /// The seed's video with chapters, subtitles and comments.
    private static let lesson = "Introduction to Tafsir"

    private let creator = Account.named("AUN_QA_CREATOR_TOKEN")
    private let viewer = Account.named("AUN_QA_VIEWER_TOKEN")
    private let admin = Account.named("AUN_QA_ADMIN_TOKEN")
    private let session = URLSession(configuration: .ephemeral)
    private let reads = Reads()
    private let period = DateInterval(start: Date(timeIntervalSinceNow: -28 * 86_400), end: Date())

    /// A signed-in account that holds one token and is never asked to do anything else.
    private struct Account: AccountServicing {
        let id: String
        let token: String

        static func named(_ variable: String) -> Account {
            let token = ProcessInfo.processInfo.environment[variable] ?? ""
            // The services refuse a token of another account than the active one.
            return Account(id: DeletionToken.accountID(of: token) ?? "", token: token)
        }

        func accounts() async throws -> [StudioAccount] { [StudioAccount(id: id)] }
        func activeAccount() async throws -> StudioAccount? { StudioAccount(id: id) }
        func beginSignIn(_ prompt: SignInPrompt) async throws -> SignInRequest { throw CoreError.forbidden }
        func completeSignIn(redirect: URL) async throws -> StudioAccount { throw CoreError.forbidden }
        func switchAccount(to id: String) async throws -> StudioAccount { throw CoreError.forbidden }
        func signOut(_ id: String) async throws { throw CoreError.forbidden }
        func setActiveChannel(_ channelID: String?) async throws { throw CoreError.forbidden }
        func accessToken() async throws -> String? { token }
    }

    /// What was read and what went wrong. The answers themselves are only handed on to the next read.
    private actor Reads {
        private(set) var done: [String] = []
        private(set) var notes: [String] = []
        private(set) var failures: [String] = []
        private var unreadable: [String] = []

        func unreadable(_ reason: String) { unreadable.append(reason) }

        func finish(_ name: String, count: Int?, seeded: Bool) {
            done.append(name)
            takeUnreadable(name)
            guard count == 0 else { return }
            if seeded {
                failures.append("\(name): empty, though the seed fills it")
            } else {
                notes.append("\(name): empty on QA")
            }
        }

        func fail(_ name: String, _ error: any Error) {
            if error as? CoreError == .featureOff {
                notes.append("\(name): switched off on QA")
            } else if unreadable.isEmpty {
                failures.append("\(name): \(Self.words(error))")
            }
            takeUnreadable(name)
        }

        func mistake(_ words: String) { failures.append(words) }

        func leaveOut(_ name: String) { notes.append("\(name): nothing on QA to ask it about") }

        private func takeUnreadable(_ name: String) {
            failures += Set(unreadable).sorted().map { "\(name): could not read \($0)" }
            unreadable = []
        }

        /// The kind of error, without the server's own words.
        private static func words(_ error: any Error) -> String {
            switch error {
            case CoreError.http(let status): "HTTP \(status)"
            case CoreError.refused(let refusal): "refused (\(refusal.code))"
            case CoreError.invalid: "the server refused the request"
            case CoreError.conflict: "conflict"
            case let error as CoreError: "\(error)"
            case let error as URLError: "network error \(error.code.rawValue)"
            default: "\(type(of: error))"
            }
        }
    }

    /// One read. Returns nil when it failed, so what depends on it is left out.
    @discardableResult
    private func read<T>(_ name: String, _ call: () async throws -> T) async -> T? {
        await run(name, seeded: false, count: { _ in nil }, call)
    }

    /// One read of a list. `seeded`: the QA seed always fills it.
    @discardableResult
    private func list<T: Collection>(_ name: String, seeded: Bool = false, _ call: () async throws -> T) async -> T? {
        await run(name, seeded: seeded, count: { $0.count }, call)
    }

    private func run<T>(
        _ name: String, seeded: Bool, count: (T) -> Int?, _ call: () async throws -> T
    ) async -> T? {
        let reads = reads
        let (heard, voice) = AsyncStream.makeStream(of: String.self)
        let answer: Result<T, any Error> = await UnreadableAnswers.$report.withValue({ voice.yield($0) }) {
            do { return .success(try await call()) } catch { return .failure(error) }
        }
        voice.finish()
        for await reason in heard { await reads.unreadable(reason) }
        switch answer {
        case .success(let value):
            await reads.finish(name, count: count(value), seeded: seeded)
            return value
        case .failure(let error):
            await reads.fail(name, error)
            return nil
        }
    }

    @Test func everyAnswerOfQACanBeRead() async throws {
        #expect(Self.qa.apiBaseURL.host()?.contains(".qa.") == true && Self.qa.adminAPIBaseURL.host()?.contains(".qa.") == true)
        let studio = NativeStudioService(baseURL: Self.qa.apiBaseURL, accounts: creator, session: session)
        let channels = await list("NativeStudioService.channels", seeded: true) { try await studio.channels() } ?? []
        // One of the seed's channels has the video with chapters and subtitles.
        var lesson: (channel: String, video: String)?
        for channel in channels where lesson == nil {
            let found = await list("NativeStudioService.content") {
                try await studio.content(channelID: channel.id, query: ContentQuery(text: Self.lesson), cursor: nil).items
            }
            lesson = found?.first { $0.title.contains(Self.lesson) }.map { (channel.id, $0.id) }
        }
        if lesson == nil { await reads.mistake("no channel of the seeded creator has the video \(Self.lesson)") }
        if let channel = channels.first(where: { $0.id == lesson?.channel }) ?? channels.first {
            let video = lesson?.video
            await studioReads(studio, channel: channel.id, video: video)
            await catalogReads(channel: channel.id, video: video)
            await viewerReads(channel: channel.id, video: video)
        }
        await liveReads(channel: channels.first?.id)
        await adminReads()

        let done = await Set(reads.done).count
        let notes = await reads.notes
        let failures = await reads.failures
        // Standard output is what `scripts/qa_read_check.py` passes on.
        let lines =
            ["QA read check: \(done) reads answered, \(failures.count) mistakes"] + failures.map { "MISTAKE \($0)" }
            + notes.map { "note: \($0)" }
        FileHandle.standardOutput.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        #expect(failures.isEmpty)
        #expect(done > 80)
    }

    // MARK: Studio

    private func studioReads(_ studio: NativeStudioService, channel: String, video: String?) async {
        await list("NativeStudioService.content", seeded: true) {
            try await studio.content(channelID: channel, query: ContentQuery(allStatuses: true), cursor: nil).items
        }
        await read("NativeStudioService.contentCounts") { try await studio.contentCounts(channelID: channel) }
        await read("NativeStudioService.contentSummary") { try await studio.contentSummary(channelID: channel, accountID: nil) }
        await list("NativeStudioService.deletedVideos") { try await studio.deletedVideos(channelID: channel, cursor: nil).items }
        await list("NativeStudioService.playlists", seeded: true) { try await studio.playlists(channelID: channel) }
        await read("NativeStudioService.creatorAccess") { try await studio.creatorAccess() }
        await read("NativeStudioService.features") { try await studio.features(channelID: channel) }
        await list("NativeStudioService.heldComments") {
            try await studio.heldComments(channelID: channel, limit: 20, accountID: creator.id).items
        }
        await studioTagReads(studio, channel: channel)
        await studioNumberReads(studio, channel: channel)
        await studioTeamReads(studio, channel: channel)
        await studioCollaborationReads(studio, channel: channel, video: video)
        if let video { await studioVideoReads(studio, channel: channel, video: video) }
    }

    /// A server without these routes yet answers 404, as the app allows for; any other failure is one.
    private func studioTagReads(_ studio: NativeStudioService, channel: String) async {
        do {
            _ = try await studio.tagSuggestions(channelID: channel, query: "", limit: 1, accountID: nil)
        } catch CoreError.notFound {
            await reads.leaveOut("NativeStudioService.tagSuggestions")
            return
        } catch {}
        await list("NativeStudioService.tagSuggestions") {
            try await studio.tagSuggestions(channelID: channel, query: "", limit: 20, accountID: nil)
        }
        // "Prayer" is in the glossary, so this asks for no translation.
        await list("NativeStudioService.tagCounterparts", seeded: true) {
            try await studio.tagCounterparts(channelID: channel, tags: ["Prayer"], accountID: nil)
        }
    }

    private func studioNumberReads(_ studio: NativeStudioService, channel: String) async {
        await read("NativeStudioService.channelStats") { try await studio.channelStats(channelID: channel, period: period) }
        await read("NativeStudioService.channelDays") {
            try await studio.channelDays(channelID: channel, period: period, accountID: nil)
        }
        await list("NativeStudioService.topVideos") {
            try await studio.topVideos(channelID: channel, period: period, limit: 5, accountID: nil)
        }
        await read("NativeStudioService.analyticsSummary") { try await studio.analyticsSummary(channelID: channel) }
        await list("NativeStudioService.dailyMetrics") { try await studio.dailyMetrics(channelID: channel, period: period) }
    }

    private func studioTeamReads(_ studio: NativeStudioService, channel: String) async {
        await list("NativeStudioService.team", seeded: true) {
            try await studio.team(channelID: channel, accountID: nil).members
        }
        await list("NativeStudioService.people") { try await studio.people(matching: Self.videosProbe, accountID: nil) }
        await read("NativeStudioService.teamActivity") {
            try await studio.teamActivity(channelID: channel, cursor: nil, accountID: nil)
        }
        await list("NativeStudioService.myInvites") { try await studio.myInvites(accountID: nil) }
        await read("NativeStudioService.brandKit") { try await studio.brandKit(channelID: channel) }
        let assets = await list("NativeStudioService.assets") { try await studio.assets(channelID: channel).assets }
        if let asset = assets?.first {
            await read("NativeStudioService.assetData") { try await studio.assetData(id: asset.id, channelID: channel) }
        } else {
            await reads.leaveOut("NativeStudioService.assetData")
        }
        await read("NativeVideosProfileService.status") {
            let status = await NativeVideosProfileService(environment: Self.qa, accounts: creator, session: session)
                .status(accountID: creator.id)
            guard status == .exists else { throw CoreError.notFound }
        }
        await read("ViewerProfilePhoto.load") {
            try await ViewerProfilePhoto(environment: Self.qa, accounts: creator, session: session).load(accountID: creator.id)
        }
    }

    private func studioVideoReads(_ studio: NativeStudioService, channel: String, video: String) async {
        await read("NativeStudioService.video") { try await studio.video(video, accountID: nil) }
        await read("NativeStudioService.videoStats") { try await studio.videoStats(videoID: video, period: period) }
        await read("NativeStudioService.retention") { try await studio.retention(videoID: video, period: period) }
        await list("NativeStudioService.captionJobs") { try await studio.captionJobs(videoID: video, channelID: channel) }
        await read("NativeStudioService.captionMinutes") { try await studio.captionMinutes(videoID: video, channelID: channel) }
        let versions = await list("NativeStudioService.captionVersions") {
            try await studio.captionVersions(videoID: video, channelID: channel).versions
        }
        if let version = versions?.first(where: { $0.state == .ready }) {
            await list("NativeStudioService.captionVersion") {
                try await studio.captionVersion(videoID: video, id: version.id, channelID: channel).cues
            }
        } else {
            await reads.leaveOut("NativeStudioService.captionVersion")
        }
    }

    // MARK: Viewer

    private func catalogReads(channel: String, video: String?) async {
        let auth = AccountAuthSession(accounts: viewer)
        let catalog = NativeCatalogService(baseURL: Self.qa.apiBaseURL, session: session, auth: auth)
        await list("NativeCatalogService.homeRails", seeded: true) { try await catalog.homeRails(limit: 12) }
        await list("NativeCatalogService.rankedHome") { try await catalog.rankedHome(language: .en, limit: 12) }
        await list("NativeCatalogService.shorts") { try await catalog.shorts(after: nil, limit: 12).items }
        await list("NativeCatalogService.trending", seeded: true) { try await catalog.trending(language: nil).videos }
        await list("NativeCatalogService.explore", seeded: true) { try await catalog.explore(language: nil).categories }
        for type in ["video", "channel", "playlist"] {
            var query = ViewerSearchQuery(text: Self.videosProbe)
            query.type = type
            await list("NativeCatalogService.search", seeded: type == "video") { try await catalog.search(query).results }
        }
        await list("NativeCatalogService.suggestions", seeded: true) { try await catalog.suggestions(for: Self.videosProbe) }
        await list("NativeCatalogService.likedVideoIDs", seeded: true) { try await catalog.likedVideoIDs() }
        await read("NativeCatalogService.channelProfile") { try await catalog.channelProfile(id: channel) }
        await list("NativeCatalogService.channelSections") { try await catalog.channelSections(id: channel) }
        await read("NativeCatalogService.channelSubscription") { try await catalog.channelSubscription(id: channel) }
        var playlist: String?
        for shelf in ViewerChannelShelf.allCases {
            let entries = await list("NativeCatalogService.channelPage", seeded: shelf != .shorts) {
                try await catalog.channelPage(id: channel, shelf: shelf, cursor: nil).data
            }
            if shelf == .playlists { playlist = entries?.first?.id }
        }
        if let playlist {
            await list("NativeCatalogService.viewerPlaylist", seeded: true) {
                try await catalog.viewerPlaylist(id: playlist).videoItems
            }
            let library = NativeLibraryService(baseURL: Self.qa.apiBaseURL, auth: auth, session: session)
            await read("NativeLibraryService.playlist") { try await library.playlist(id: playlist) }
            await list("NativeLibraryService.playlistVideos", seeded: true) { try await library.playlistVideos(id: playlist) }
        }
        guard let video else { return }
        await read("NativeCatalogService.video") { try await catalog.video(id: video) }
        await list("NativeCatalogService.videoComments", seeded: true) {
            try await catalog.videoComments(id: video, cursor: nil).comments
        }
        await list("NativeCatalogService.collaborators") { try await catalog.collaborators(of: .video(video)) }
        await list("NativeCatalogService.chapters", seeded: true) { try await catalog.chapters(videoID: video) }
        let tracks = await list("NativeCatalogService.subtitles", seeded: true) { try await catalog.subtitles(videoID: video) }
        if let address = tracks?.first?.url {
            await list("NativeCatalogService.subtitleText") { try await catalog.subtitleText(url: address) }
        } else {
            await reads.leaveOut("NativeCatalogService.subtitleText")
        }
    }

    private func viewerReads(channel: String, video: String?) async {
        let api = Self.qa.apiBaseURL
        let auth = AccountAuthSession(accounts: viewer)
        let library = NativeLibraryService(baseURL: api, auth: auth, session: session)
        await list("NativeLibraryService.liked", seeded: true) { try await library.liked(cursor: nil).items }
        await list("NativeLibraryService.history") { try await library.history(cursor: nil).items }
        await read("NativeLibraryService.isHistoryPaused") { try await library.isHistoryPaused() }
        await list("NativeLibraryService.watchLater") { try await library.watchLater(cursor: nil).items }
        // Personal playlists only: the seed's belong to channels.
        await list("NativeLibraryService.playlists") { try await library.playlists(cursor: nil).items }
        let blocks = NativeViewerBlocks(baseURL: api, auth: auth, session: session)
        await list("NativeViewerBlocks.blocks") { try await blocks.blocks() }
        let feed = NativeSubscriptionFeed(baseURL: api, auth: auth, session: session)
        await list("NativeSubscriptionFeed.feed", seeded: true) { try await feed.feed(cursor: nil).data }
        await list("NativeSubscriptionFeed.channels", seeded: true) { try await feed.channels(.init(), page: 1).data }
        await list("NativeSubscriptionFeed.row", seeded: true) { try await feed.row(page: 1).data }
        await list("NativeSubscriptionFeed.channelIDs", seeded: true) { try await feed.channelIDs() }
        await read("NativeSubscriptionFeed.hasChannels") { try await feed.hasChannels() }
        await read("NativeSubscriptionFeed.invitations") { try await feed.invitations() }
        let notifications = NativeNotificationsService(baseURL: api, auth: auth, session: session)
        await read("NativeNotificationsService.badge") { try await notifications.badge() }
        await list("NativeNotificationsService.list") { try await notifications.list().0 }
        // The creator hears about comments and subscribers, the viewer about new videos: other kinds of rows.
        await list("NativeNotificationsService.list") {
            try await NativeNotificationsService(baseURL: api, auth: AccountAuthSession(accounts: creator), session: session)
                .list(limit: 50).0
        }
        await read("NativeNotificationsService.collaborationNotices") { try await notifications.collaborationNotices() }
        await read("NativeNotificationsService.quietHours") { try await notifications.quietHours() }
        let events = NativeEventsService(baseURL: api, auth: auth, session: session)
        await read("NativeEventsService.viewerFeatures") { try await events.viewerFeatures() }
        await list("NativeEventsService.upcomingEvents") { try await events.upcomingEvents() }
        await read("NativeSiteThemeService.siteTheme") {
            try await NativeSiteThemeService(adminAPIBaseURL: Self.qa.adminAPIBaseURL, session: session).siteTheme()
        }
        let engagement = NativeEngagementService(baseURL: api, auth: auth, session: session)
        await read("NativeEngagementService.channel") { try await engagement.channel(id: channel) }
        await read("NativeEngagementService.subscription") { try await engagement.subscription(channelID: channel) }
        await read("NativeEngagementService.bell") { try await engagement.bell(channelID: channel) }
        await communityReads(channel: channel, auth: auth)
        guard let video else { return }
        await read("NativeLibraryService.isInWatchLater") { try await library.isInWatchLater(videoID: video) }
        await read("NativeEngagementService.engagement") { try await engagement.engagement(videoID: video) }
        let comments = NativeVideoCommentsService(videoID: video, baseURL: api, auth: auth, session: session)
        let written = await list("NativeVideoCommentsService.comments", seeded: true) {
            try await comments.comments(sort: .top, cursor: nil).comments
        }
        if let comment = written?.first {
            await list("NativeVideoCommentsService.replies") { try await comments.replies(to: comment.id, cursor: nil).items }
        } else {
            await reads.leaveOut("NativeVideoCommentsService.replies")
        }
        let downloads = NativeOfflineDownloadsService(baseURL: api, auth: auth, session: session)
        await read("NativeOfflineDownloadsService.viewerFeatures") { try await downloads.viewerFeatures() }
        await read("NativeOfflineDownloadsService.fetchRevocations") { try await downloads.fetchRevocations(since: 0) }
        await list("NativeOfflineDownloadsService.syncAvailability") { try await downloads.syncAvailability(videoIds: [video]) }
        await read("NativeOfflineDownloadsService.fetchAudioStream") { try await downloads.fetchAudioStream(videoId: video) }
    }

    private func communityReads(channel: String, auth: AccountAuthSession) async {
        let community = NativeCommunityService(baseURL: Self.qa.apiBaseURL, auth: auth, session: session)
        await list("NativeCommunityService.channelVideos", seeded: true) {
            try await community.channelVideos(channelID: channel, cursor: nil).items
        }
        let posts = await list("NativeCommunityService.posts", seeded: true) {
            try await community.posts(channelID: channel, page: 1).items
        }
        guard let post = posts?.first else { return }
        await read("NativeCommunityService.post") { try await community.post(channelID: channel, id: post.id) }
        await read("NativeCommunityService.channelID") { try await community.channelID(ofPost: post.id) }
        let comments = community.comments(of: post)
        let written = await list("NativePostCommentsService.comments") {
            try await comments.comments(sort: .top, cursor: nil).comments
        }
        if let comment = written?.first {
            await list("NativePostCommentsService.replies") { try await comments.replies(to: comment.id, cursor: nil).items }
        } else {
            await reads.leaveOut("NativePostCommentsService.replies")
        }
    }

    // MARK: Admin

    private func adminReads() async {
        let api = Self.qa.adminAPIBaseURL
        let review = NativeReviewService(adminAPI: api, videosAPI: Self.qa.apiBaseURL, accounts: admin, session: session)
        await list("NativeReviewService.profile", seeded: true) { try await review.profile().roles }
        var waiting: [ReviewItem] = []
        for tab in ReviewTab.allCases {
            waiting +=
                await list("NativeReviewService.queue") {
                    try await review.queue(tab, query: nil, cursor: nil).items
                } ?? []
        }
        if let item = waiting.first {
            await read("NativeReviewService.detail") { try await review.detail(item.id) }
        } else {
            await reads.leaveOut("NativeReviewService.detail")
        }
        let decisions = NativeAdminDecisions(adminAPI: api, accounts: admin, review: review, session: session)
        for kind in AdminDecision.Kind.allCases {
            let items = await list("NativeAdminDecisions.list") { try await decisions.list(kind, .en).items }
            if let item = items?.first {
                await read("NativeAdminDecisions.detail") { try await decisions.detail(kind, item.ref, .en) }
                if item.videoID != nil { await read("NativeAdminDecisions.video") { try await decisions.video(item) } }
            } else {
                await reads.leaveOut("NativeAdminDecisions.detail (\(kind.rawValue))")
            }
        }
        let people = NativeAdminPeople(adminAPI: api, accounts: admin, session: session)
        await list("NativeAdminPeople.tiers", seeded: true) { try await people.tiers(.en) }
        let found = await list("NativeAdminPeople.people", seeded: true) { try await people.people("", .en).items }
        if let person = found?.first { await read("NativeAdminPeople.person") { try await people.person(person.id, .en) } }
        let channels = await list("NativeAdminPeople.channels", seeded: true) { try await people.channels("", .en).items }
        if let channel = channels?.first { await read("NativeAdminPeople.channel") { try await people.channel(channel.id, .en) } }
        let figures = NativeAdminFigures(adminAPI: api, accounts: admin, session: session)
        await read("NativeAdminFigures.overview") { try await figures.overview(.en) }
        for figure in AdminFigure.allCases {
            await read("NativeAdminFigures.figures") { try await figures.figures(figure, days: 30, .en) }
        }
        await read("NativeAdminFigures.widgets") { try await figures.widgets([7: Set(AdminFigurePart.allCases)], .en) }
        let work = NativeAdminWork(adminAPI: api, accounts: admin, session: session)
        await list("NativeAdminWork.causes") { try await work.causes(.en).causes }
        let jobs = await list("NativeAdminWork.jobs") { try await work.jobs(.en).jobs }
        if let job = jobs?.first {
            await read("NativeAdminWork.job") { try await work.job(job.id, .en) }
        } else {
            await reads.leaveOut("NativeAdminWork.job")
        }
        await list("NativeAdminChecks.checks", seeded: true) {
            try await NativeAdminChecks(adminAPI: api, accounts: admin, session: session).checks()
        }
        let alerts = NativeAdminAlerts(adminAPI: api, accounts: admin, session: session)
        for reviewsOnly in [true, false] {
            await read("NativeAdminAlerts.alerts") { try await alerts.alerts(reviewsOnly: reviewsOnly) }
        }
    }
}

extension QAReadCheckTests {
    // MARK: Live

    private func liveReads(channel: String?) async {
        let api = Self.qa.apiBaseURL
        let auth = AccountAuthSession(accounts: viewer)
        let live = NativeLiveService(baseURL: api, session: session, auth: auth)
        await read("NativeLiveService.features") { await live.features() }
        var streams: [LiveStream] = []
        for status in [LiveStatus.scheduled, .live, .ended] {
            streams += await list("NativeLiveService.streams") { try await live.streams(status, event: nil) } ?? []
        }
        if let stream = streams.first {
            let chat = NativeLiveChatService(baseURL: api, auth: auth, session: session)
            await read("NativeLiveService.stream") { try await live.stream(id: stream.id) }
            await read("NativeLiveService.state") { try await live.state(id: stream.id) }
            await read("NativeLiveService.chat") { try await live.chat(id: stream.id) }
            await read("NativeLiveService.chatReplay") { try await live.chatReplay(id: stream.id, fromMs: 0, toMs: 60_000) }
            await read("NativeLiveChatService.viewerState") { try await chat.viewerState(streamID: stream.id) }
        } else {
            for name in ["stream", "state", "chat", "chatReplay"] { await reads.leaveOut("NativeLiveService.\(name)") }
            await reads.leaveOut("NativeLiveChatService.viewerState")
        }
        guard let channel else { return }
        for status in [LiveStatus.live, .scheduled, .ended] {
            await list("NativeLiveService.channelStreams") {
                try await live.channelStreams(channelID: channel, status: status, cursor: nil).streams
            }
        }
        let studio = NativeStudioService(baseURL: api, accounts: creator, session: session)
        let own = await list("NativeStudioService.liveStreams") { try await studio.liveStreams(channelID: channel) }
        guard let stream = own?.first else {
            for name in ["liveState", "liveChat"] { await reads.leaveOut("NativeStudioService.\(name)") }
            await reads.leaveOut("NativeLiveChatService.held")
            return
        }
        await read("NativeStudioService.liveState") { try await studio.liveState(streamID: stream.id, channelID: channel) }
        await read("NativeStudioService.liveChat") { try await studio.liveChat(streamID: stream.id, channelID: channel) }
        await list("NativeLiveChatService.held") {
            try await NativeLiveChatService(baseURL: api, auth: AccountAuthSession(accounts: creator), session: session)
                .held(streamID: stream.id)
        }
    }
}

extension QAReadCheckTests {
    private func studioCollaborationReads(_ studio: NativeStudioService, channel: String, video: String?) async {
        await list("NativeStudioService.channelsToInvite") {
            try await studio.channelsToInvite(matching: Self.videosProbe, accountID: nil)
        }
        await read("NativeStudioService.collaborationSettings") {
            try await studio.collaborationSettings(channelID: channel, refusedCursor: nil, accountID: nil)
        }
        if let video {
            await read("NativeStudioService.collaborators") { try await studio.collaborators(of: .video(video), accountID: nil) }
        }
        var rows: [Collaboration] = []
        for view in CollaborationView.allCases {
            rows +=
                await list("NativeStudioService.collaborations") {
                    try await studio.collaborations(view, channelID: channel, cursor: nil, accountID: nil).items
                } ?? []
        }
        if let shared = rows.first(where: \.opensAnalytics) {
            await read("NativeStudioService.collaborationAnalytics") {
                try await studio.collaborationAnalytics(id: shared.id, period: period, accountID: nil)
            }
        } else {
            await reads.leaveOut("NativeStudioService.collaborationAnalytics")
        }
        guard let row = rows.first(where: { $0.item != nil }) else {
            for name in ["collaboration", "collaborationPreview", "collaborationCaption"] {
                await reads.leaveOut("NativeStudioService.\(name)")
            }
            return
        }
        await read("NativeStudioService.collaboration") { try await studio.collaboration(id: row.id, accountID: nil) }
        let preview = await read("NativeStudioService.collaborationPreview") {
            try await studio.collaborationPreview(id: row.id, accountID: nil)
        }
        if let caption = preview?.captions.first {
            await read("NativeStudioService.collaborationCaption") {
                try await studio.collaborationCaption(caption, accountID: nil)
            }
        } else {
            await reads.leaveOut("NativeStudioService.collaborationCaption")
        }
    }
}
