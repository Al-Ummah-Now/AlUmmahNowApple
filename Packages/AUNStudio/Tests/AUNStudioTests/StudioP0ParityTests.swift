import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// Controllable `StudioServicing` double for testing capabilities, pagination, and async race guards.
private actor ParityStudioStub: StudioServicing {
    var channelList: [StudioChannel]
    var featuresHandler: @Sendable (String?) async throws -> UserFeatures
    var statsHandler: @Sendable (String) async throws -> ChannelStats
    var contentHandler: @Sendable (String, ContentQuery, String?) async throws -> ContentPage
    var countsHandler: @Sendable (String) async throws -> ContentCounts
    private(set) var playlistRequests = 0
    var playlistsHandler: @Sendable (String) async throws -> [StudioPlaylist]
    var channelsHandler: (@Sendable () async throws -> [StudioChannel])?
    private(set) var statsProbedChannels: [String] = []
    private(set) var lastQuery: ContentQuery?

    init(
        channels: [StudioChannel] = FixtureStudioService.channels,
        features: @escaping @Sendable (String?) async throws -> UserFeatures = { _ in .all },
        stats: @escaping @Sendable (String) async throws -> ChannelStats = { _ in ChannelStats(totalViews: 0) },
        content: @escaping @Sendable (String, ContentQuery, String?) async throws -> ContentPage = { _, _, _ in
            ContentPage(items: [], cursor: nil)
        },
        counts: @escaping @Sendable (String) async throws -> ContentCounts = { _ in [:] },
        playlists: @escaping @Sendable (String) async throws -> [StudioPlaylist] = { _ in [] }
    ) {
        channelList = channels
        featuresHandler = features
        statsHandler = stats
        contentHandler = content
        countsHandler = counts
        playlistsHandler = playlists
    }

    func setChannelsHandler(_ handler: @escaping @Sendable () async throws -> [StudioChannel]) {
        channelsHandler = handler
    }

    func setFeaturesHandler(_ handler: @escaping @Sendable (String?) async throws -> UserFeatures) {
        featuresHandler = handler
    }

    func setStatsHandler(_ handler: @escaping @Sendable (String) async throws -> ChannelStats) {
        statsHandler = handler
    }

    func channels() async throws -> [StudioChannel] {
        if let channelsHandler { return try await channelsHandler() }
        return channelList
    }

    func features(channelID: String?) async throws -> UserFeatures {
        try await featuresHandler(channelID)
    }

    func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats {
        statsProbedChannels.append(channelID)
        return try await statsHandler(channelID)
    }

    func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        lastQuery = query
        return try await contentHandler(channelID, query, cursor)
    }

    func contentCounts(channelID: String) async throws -> ContentCounts {
        try await countsHandler(channelID)
    }

    func playlists(channelID: String) async throws -> [StudioPlaylist] {
        playlistRequests += 1
        return try await playlistsHandler(channelID)
    }

    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        UploadTicket(videoID: "v1", tusSessionID: "s", chunkSize: 1 << 20)
    }
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        UploadTicket(videoID: videoID, tusSessionID: "s", chunkSize: 1 << 20)
    }
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {}
    func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        (URL(string: "https://fixtures.invalid/api/videos/tus")!, [:])
    }
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {}
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {}
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {}
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {}
    func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult { BulkResult(items: []) }
    func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws {}
    func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?) {
        ([], nil)
    }
    func restoreVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func purgeVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats {
        VideoStats(videoID: videoID, title: "", views: 0)
    }
}

/// Regression tests for Apple Studio P0 parity bugs: role capabilities, async races, filters, pagination, and RTL charts.
@MainActor
struct StudioP0ParityTests {
    private func makeSession(
        studio: any StudioServicing,
        accounts: FixtureAccountService = FixtureAccountService(signedIn: [FixtureAccountService.creator])
    ) -> (StudioSession, UserDefaults) {
        let store = UserDefaults(suiteName: "studio-p0-\(UUID().uuidString)")!
        let services = StudioServices(
            environment: .qa, accounts: accounts, studio: studio, transfer: FixtureTUSTransfer(), search: FixtureSearchService())
        return (StudioSession(services: services, authenticator: FixtureWebAuthenticator(), defaults: store), store)
    }

    @Test func moderatorRoleHasAccessibleChannelWithCapabilityGatedSections() async {
        let moderatorOnly = StudioChannel(
            id: "mod-channel", name: "Moderation Desk", role: .moderator, capabilities: ["comment.moderate"])
        let studio = ParityStudioStub(channels: [moderatorOnly])
        let (session, _) = makeSession(studio: studio)

        await session.start()

        #expect(session.channels.map(\.id) == ["mod-channel"])
        #expect(session.channel?.id == "mod-channel")
        #expect(!session.showsUpload)
        #expect(!session.showsAnalytics)
        #expect(!session.showsContent)
        #expect(!session.showsDeleted)
        #expect(session.showsDashboard)
        #expect(await studio.statsProbedChannels.isEmpty, "analytics must not be probed without analytics.view")
        #if os(iOS)
            let tabs = StudioShell.visibleTabs(for: session)
            #expect(tabs.contains(.home))
            #expect(!tabs.contains(.create))
            #expect(!tabs.contains(.analytics))
            #expect(!tabs.contains(.content))
        #elseif os(macOS)
            let sections = StudioShell.sections(for: session)
            #expect(sections.contains(.home))
            #expect(!sections.contains(.upload))
            #expect(!sections.contains(.live))
            #expect(!sections.contains(.analytics))
            #expect(!sections.contains(.content))
            #expect(!sections.contains(.deleted))
        #endif
    }

    @Test func suspendedChannelIsAccessibleWithoutUpload() async {
        let suspended = StudioChannel(
            id: "suspended-channel", name: "Paused", isMain: true, role: .owner, isSuspended: true)
        let studio = ParityStudioStub(channels: [suspended])
        let (session, _) = makeSession(studio: studio)

        await session.start()

        #expect(session.channels.map(\.id) == ["suspended-channel"])
        #expect(session.channel?.id == "suspended-channel")
        #expect(!session.showsUpload)
    }

    @Test func probeAnalyticsHidesSectionOnForbidden() async {
        let owner = StudioChannel(id: "owner-ch", name: "Owner", isMain: true, role: .owner)
        let studio = ParityStudioStub(channels: [owner], stats: { _ in throw CoreError.forbidden })
        let (session, _) = makeSession(studio: studio)

        await session.start()

        #expect(!session.showsAnalytics)
        #expect(session.hiddenSections.contains(.analytics))
    }

    @Test func staleChannelSwitchNeverOverwritesNewerSelectionOrFeatures() async {
        let chA = StudioChannel(id: "ch-a", name: "Channel A", isMain: true, role: .owner)
        let chB = StudioChannel(id: "ch-b", name: "Channel B", role: .owner)
        let chC = StudioChannel(id: "ch-c", name: "Channel C", role: .owner)
        let (bStarted, signalBStarted) = AsyncStream<Void>.makeStream()
        let (bRelease, releaseB) = AsyncStream<Void>.makeStream()
        let studio = ParityStudioStub(channels: [chA, chB, chC])
        let (session, store) = makeSession(studio: studio)
        await session.start()

        await studio.setFeaturesHandler { channelID in
            if channelID == "ch-b" {
                signalBStarted.yield(())
                for await _ in bRelease { break }
                return UserFeatures(on: [])
            }
            return UserFeatures(on: [.upload])
        }
        await studio.setStatsHandler { channelID in
            if channelID == "ch-b" {
                for await _ in bRelease { break }
                throw CoreError.forbidden
            }
            return ChannelStats(totalViews: 10)
        }

        let slowSelectB = Task { await session.select(chB) }
        for await _ in bStarted { break }

        await session.select(chC)
        #expect(session.channel?.id == "ch-c")
        #expect(session.showsUpload)
        #expect(session.showsAnalytics)
        #expect(store.string(forKey: StudioSession.channelKey(FixtureAccountService.creator.id)) == "ch-c")

        releaseB.yield(())
        releaseB.yield(())
        await slowSelectB.value

        #expect(session.channel?.id == "ch-c")
        #expect(session.showsUpload, "stale ch-b features must not overwrite ch-c")
        #expect(session.showsAnalytics, "stale ch-b forbidden probe must not hide ch-c analytics")
        #expect(store.string(forKey: StudioSession.channelKey(FixtureAccountService.creator.id)) == "ch-c")
    }

    @Test func staleLoadChannelsNeverOverwritesAfterAccountSwitch() async {
        let accountB = StudioAccount(id: "account-b", email: "b@example.org")
        let accounts = FixtureAccountService(signedIn: [FixtureAccountService.creator, accountB])
        let chA = StudioChannel(id: "ch-a", name: "A", isMain: true, role: .owner)
        let chB = StudioChannel(id: "ch-b", name: "B", isMain: true, role: .owner)
        let (aStarted, signalAStarted) = AsyncStream<Void>.makeStream()
        let (aRelease, releaseA) = AsyncStream<Void>.makeStream()
        let studio = ParityStudioStub(channels: [chB])
        let (session, _) = makeSession(studio: studio, accounts: accounts)
        await session.start()

        await studio.setChannelsHandler {
            let active = await accounts.activeAccount()?.id
            if active == FixtureAccountService.creator.id {
                signalAStarted.yield(())
                for await _ in aRelease { break }
                return [chA]
            }
            return [chB]
        }

        let slowLoadA = Task { await session.loadChannels() }
        for await _ in aStarted { break }

        await session.switchAccount(to: accountB.id)
        #expect(session.account?.id == accountB.id)
        #expect(session.channel?.id == "ch-b")

        releaseA.yield(())
        await slowLoadA.value

        #expect(session.account?.id == accountB.id)
        #expect(session.channel?.id == "ch-b")
        #expect(session.allChannels.map(\.id) == ["ch-b"])
    }

    @Test func adoptIsolatesComposerFilesAndResetsPlaylistsAcrossAccounts() async throws {
        let accountB = StudioAccount(id: "account-b", email: "b@example.org")
        let accounts = FixtureAccountService(signedIn: [FixtureAccountService.creator, accountB])
        let (session, _) = makeSession(studio: FixtureStudioService(), accounts: accounts)
        await session.start()

        let fileA = FileManager.default.temporaryDirectory.appending(path: "acct-a-\(UUID().uuidString).mp4")
        try Data(repeating: 1, count: 64).write(to: fileA)
        defer { try? FileManager.default.removeItem(at: fileA) }

        session.composer.add([try #require(PickedVideo.make(file: fileA, ownsFile: false))])
        await session.composer.loadPlaylists(channelID: "fixture-channel", studio: session.services.studio)
        session.composer.togglePlaylist("fixture-playlist-1")
        #expect(session.composer.files.count == 1)
        #expect(!session.composer.playlists.isEmpty)

        let form = session.composer
        form.scheduleEnabled = true
        form.settings.titlePattern = "Private series"
        form.settings.description = "Private draft"
        form.settings.visibility = .private
        form.settings.preEncode = true
        form.tags.text = "private"
        let settings = form.settings
        let generation = form.pickGeneration
        await session.switchAccount(to: accountB.id)
        #expect(form.settings == UploadSettings())
        #expect(form.tags.text.isEmpty && !form.scheduleEnabled)
        let late = try TermsTest.job().file
        form.add([try #require(PickedVideo.make(file: late, ownsFile: true))], from: generation)
        #expect(!FileManager.default.fileExists(atPath: late.path))
        #expect(session.composer.files.isEmpty, "Account A's staged files must not leak into Account B")
        #expect(session.composer.playlists.isEmpty)
        #expect(session.composer.settings.playlistIDs.isEmpty)

        // Switching back restores Account A's isolated draft files.
        await session.switchAccount(to: FixtureAccountService.creator.id)
        #expect(session.composer.files.map(\.file) == [fileA])
        #expect(form.settings == settings && form.tags.text == "private" && form.scheduleEnabled)
        form.discard(of: FixtureAccountService.creator.id)
        #expect(form.settings == UploadSettings() && form.tags.text.isEmpty && !form.scheduleEnabled)
    }

    @Test func switchingAccountsRestartsThePlaylistTaskEvenForTheSameChannel() {
        let composer = UploadComposer()
        composer.switchAccount(to: "a")
        let first = composer.playlistRequest(channelID: "shared")
        composer.switchAccount(to: "b")
        #expect(first != composer.playlistRequest(channelID: "shared"))
    }

    @Test func reauthenticationRestoresCredentialsAndPreservesCurrentChannel() async throws {
        var expired = FixtureAccountService.creator
        expired.needsReauth = true
        let (session, defaults) = makeSession(
            studio: ParityStudioStub(), accounts: FixtureAccountService(signedIn: [expired]))
        await session.start()
        let current = try #require(session.channel)
        let other = try #require(session.channels.first { $0.id != current.id })
        defaults.set(other.id, forKey: StudioSession.channelKey(expired.id))
        await session.adopt(FixtureAccountService.creator)
        #expect(session.account?.needsReauth == false)
        #expect(session.uploads.signedInAccounts.contains(expired.id))
        #expect(session.channel?.id == current.id)
    }

    @Test func sameAccountReauthenticationKeepsTheContentChannelDuringRefresh() async throws {
        let studio = ParityStudioStub()
        let (session, _) = makeSession(studio: studio)
        await session.start()
        let channel = try #require(session.channel)
        let active = try #require(session.account)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (waiting, release) = AsyncStream<Void>.makeStream()
        await studio.setChannelsHandler {
            signal.yield(())
            for await _ in waiting { break }
            return [channel]
        }
        session.notice = StudioNotice("studio.error.signIn")
        let refresh = Task { await session.adopt(active) }
        for await _ in started { break }
        #expect(session.channel == channel)
        #expect(session.allChannels.contains(channel))
        release.finish()
        await refresh.value
        #expect(session.notice == nil)
    }

}

extension StudioP0ParityTests {
    @Test func detachedComposerCannotRequestPlaylists() async {
        let composer = UploadComposer()
        let studio = ParityStudioStub()
        composer.switchAccount(to: "a")
        #expect(composer.playlistRequest(channelID: nil) == nil)
        composer.discard(of: "a")
        #expect(composer.playlistRequest(channelID: "c") == nil)
        await composer.loadPlaylists(channelID: "c", studio: studio)
        #expect(await studio.playlistRequests == 0)
        composer.switchAccount(to: "b")
        #expect(composer.playlistRequest(channelID: "c") != nil)
        await composer.loadPlaylists(channelID: "c", studio: studio)
        #expect(await studio.playlistRequests == 1)
    }

    @Test func lastSignOutClearsDetachedEditsAndPlaylistState() async {
        let studio = ParityStudioStub(playlists: { _ in [StudioPlaylist(id: "old", title: "Talks")] })
        let (session, _) = makeSession(studio: studio)
        await session.start()
        let form = session.composer
        session.onBeforeSignOut = { _, _ in
            form.tags.text = "late edit"
            form.scheduleEnabled = true
            form.settings.description = "old draft"
            await form.loadPlaylists(channelID: "c", studio: studio)
        }
        await session.signOut(FixtureAccountService.creator.id)
        #expect(session.account == nil)
        #expect(form.tags.text.isEmpty && !form.scheduleEnabled && form.settings == UploadSettings())
        #expect(form.playlists.isEmpty && !form.playlistsLoading)
        #expect(await studio.playlistRequests == 0)
    }

    @Test func cancellingAWindowLeavesTheSharedPlaylistRequestAlive() async {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (waiting, release) = AsyncStream<Void>.makeStream()
        let studio = ParityStudioStub(playlists: { _ in
            signal.yield(())
            for await _ in waiting { break }
            try Task.checkCancellation()
            return [StudioPlaylist(id: "p", title: "Talks")]
        })
        let composer = UploadComposer()
        composer.switchAccount(to: "a")
        let first = Task { await composer.loadPlaylists(channelID: "c", studio: studio) }
        for await _ in started { break }
        let second = Task { await composer.loadPlaylists(channelID: "c", studio: studio) }
        await Task.yield()
        first.cancel()
        release.finish()
        await first.value
        await second.value
        #expect(await studio.playlistRequests == 1)
        #expect(composer.playlists.map(\.id) == ["p"])
        #expect(!composer.playlistsLoading)
        await composer.loadPlaylists(channelID: "c", studio: ParityStudioStub(playlists: { _ in throw CancellationError() }))
        #expect(!composer.playlistsLoading)
    }

    @Test func composerLoadPlaylistsIgnoresStaleChannelResponse() async {
        let (aStarted, signalAStarted) = AsyncStream<Void>.makeStream()
        let (aRelease, releaseA) = AsyncStream<Void>.makeStream()
        let studio = ParityStudioStub(playlists: { channelID in
            if channelID == "ch-a" {
                signalAStarted.yield(())
                for await _ in aRelease { break }
                return [StudioPlaylist(id: "pl-a", title: "Channel A List")]
            }
            return [StudioPlaylist(id: "pl-b", title: "Channel B List")]
        })
        let composer = UploadComposer()
        composer.accountID = "acct-1"

        let loadA = Task { await composer.loadPlaylists(channelID: "ch-a", studio: studio) }
        for await _ in aStarted { break }

        await composer.loadPlaylists(channelID: "ch-b", studio: studio)
        #expect(composer.playlists.map(\.id) == ["pl-b"])

        releaseA.yield(())
        await loadA.value
        #expect(composer.playlists.map(\.id) == ["pl-b"])
        #expect(!composer.playlistsLoading)
    }

    @Test func contentModelReloadCancelsInFlightLoadMore() async throws {
        let (moreStarted, signalMoreStarted) = AsyncStream<Void>.makeStream()
        let (moreRelease, releaseMore) = AsyncStream<Void>.makeStream()
        let studio = ParityStudioStub(content: { _, query, cursor in
            if query.status == .published && cursor == nil {
                return ContentPage(
                    items: [StudioVideo(id: "pub-1", title: "Published 1", studioStatus: .published)], cursor: "page-2")
            }
            if query.status == .published && cursor == "page-2" {
                signalMoreStarted.yield(())
                for await _ in moreRelease { break }
                return ContentPage(
                    items: [StudioVideo(id: "pub-2-stale", title: "Stale Page 2", studioStatus: .published)], cursor: nil)
            }
            return ContentPage(items: [StudioVideo(id: "draft-1", title: "Draft 1", studioStatus: .drafts)], cursor: nil)
        })
        let services = StudioServices(
            environment: .qa, accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]), studio: studio,
            transfer: FixtureTUSTransfer(), search: FixtureSearchService())
        let model = ContentModel(channelID: "ch-1", services: services)
        model.reload()
        for _ in 0..<100 where model.state != .loaded { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.items.map(\.id) == ["pub-1"])
        #expect(model.cursor == "page-2")

        let loadMoreTask = Task { await model.loadMore() }
        for await _ in moreStarted { break }

        model.list = .status(.drafts)
        for _ in 0..<100 where model.state != .loaded || model.items.map(\.id) != ["draft-1"] {
            try await Task.sleep(for: .milliseconds(10))
        }

        releaseMore.yield(())
        await loadMoreTask.value

        #expect(model.items.map(\.id) == ["draft-1"], "stale loadMore page must never append onto the newly selected tab")
        #expect(model.state == .loaded)
    }

    @Test func contentModelFiltersVisibilityAndGatesReviewTabsOnCounts() async throws {
        let studio = ParityStudioStub(
            content: { _, query, _ in
                let all = [
                    StudioVideo(id: "v-pub", title: "Public", isPublic: true, studioStatus: .published),
                    StudioVideo(id: "v-priv", title: "Private", isPublic: false, studioStatus: .published),
                ]
                let filtered = all.filter {
                    query.visibility == .all
                        || (query.visibility == .public && $0.isPublic)
                        || (query.visibility == .private && !$0.isPublic)
                }
                return ContentPage(items: filtered, cursor: nil)
            },
            counts: { _ in [.published: 2, .inReview: 1, .notApproved: 0] }
        )
        let services = StudioServices(
            environment: .qa, accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]), studio: studio,
            transfer: FixtureTUSTransfer(), search: FixtureSearchService())
        let model = ContentModel(channelID: "ch-1", services: services)
        #expect(!model.visibleStatuses.contains(.inReview))
        #expect(!model.visibleStatuses.contains(.notApproved))

        model.reload()
        for _ in 0..<100 where model.state != .loaded { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.items.count == 2)
        #expect(model.visibleStatuses.contains(.inReview))
        #expect(!model.visibleStatuses.contains(.notApproved))

        model.filters.visibility = .private
        for _ in 0..<100 where model.items.map(\.id) != ["v-priv"] { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await studio.lastQuery?.visibility == .private)
        #expect(model.items.map(\.id) == ["v-priv"])
    }

    @Test func dashboardHidesVideoSectionsForModeratorAndDropsStaleReadsOnAccountSwitch() async throws {
        let moderator = FixtureStudioService.channels[2]
        let modModel = DashboardModel(
            accountID: FixtureAccountService.creator.id, channel: moderator, services: .fixtures(signedIn: true))
        #expect(modModel.recentPhase == .hidden)
        #expect(modModel.queuePhase == .hidden)
        #expect(modModel.heldPhase == .idle)
        await modModel.load()
        #expect(modModel.recentPhase == .hidden)
        #expect(modModel.queuePhase == .hidden)
        #expect(modModel.heldPhase == .ready)
        #expect(!modModel.isHollow)

        let accountB = StudioAccount(id: "account-b")
        let accounts = FixtureAccountService(signedIn: [FixtureAccountService.creator, accountB])
        let (started, signalStarted) = AsyncStream<Void>.makeStream()
        let (release, signalRelease) = AsyncStream<Void>.makeStream()
        let studio = ParityStudioStub(content: { _, _, _ in
            signalStarted.yield(())
            for await _ in release { break }
            return ContentPage(items: [StudioVideo(id: "stale", title: "Stale")], cursor: nil)
        })
        let services = StudioServices(
            environment: .qa, accounts: accounts, studio: studio, transfer: FixtureTUSTransfer(), search: FixtureSearchService())
        let staleModel = DashboardModel(
            accountID: FixtureAccountService.creator.id, channel: FixtureStudioService.channels[0], services: services)

        let loadTask = Task { await staleModel.loadRecent() }
        for await _ in started { break }
        _ = try await accounts.switchAccount(to: accountB.id)
        for _ in 0..<3 { signalRelease.yield(()) }
        await loadTask.value

        #expect(staleModel.recent.isEmpty, "stale loadRecent must not publish after account switch")
        #expect(staleModel.recentPhase == .idle)
    }

    @Test func captionsVideoListPaginatesPastFiftyAndSwitchesStatus() async {
        let page1 = (1...50).map { StudioVideo(id: "v-\($0)", title: "Video \($0)", studioStatus: .published) }
        let page2 = (51...65).map { StudioVideo(id: "v-\($0)", title: "Video \($0)", studioStatus: .published) }
        let drafts = [StudioVideo(id: "d-1", title: "Draft 1", studioStatus: .drafts)]
        let studio = ParityStudioStub(content: { _, query, cursor in
            if query.status == .drafts {
                return ContentPage(items: drafts, cursor: nil)
            }
            if cursor == nil {
                return ContentPage(items: page1, cursor: "next-50")
            }
            return ContentPage(items: page2, cursor: nil)
        })
        let services = StudioServices(
            environment: .qa, accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]), studio: studio,
            transfer: FixtureTUSTransfer(), search: FixtureSearchService())
        let list = CaptionsVideoListModel(services: services, channelID: "ch-1", accountID: FixtureAccountService.creator.id)

        await list.load(debounce: false)
        #expect(list.videos.count == 50)
        #expect(list.cursor == "next-50")
        #expect(list.selected == "v-1")

        await list.loadMore()
        #expect(list.videos.count == 65)
        #expect(list.cursor == nil)
        #expect(list.videos.last?.id == "v-65")

        list.status = .drafts
        await list.load(debounce: false)
        #expect(list.videos.map(\.id) == ["d-1"])
        #expect(list.selected == "d-1")
    }

    @Test func retentionChartMirrorsPlotPositionsInRTL() {
        #expect(RetentionChart.plotPosition(for: 0, rtl: false) == 0)
        #expect(RetentionChart.plotPosition(for: 25, rtl: false) == 25)
        #expect(RetentionChart.plotPosition(for: 100, rtl: false) == 100)

        #expect(RetentionChart.plotPosition(for: 0, rtl: true) == 100)
        #expect(RetentionChart.plotPosition(for: 25, rtl: true) == 75)
        #expect(RetentionChart.plotPosition(for: 100, rtl: true) == 0)

        #expect(RetentionChart.bucket(atPlotPosition: 0, rtl: true) == 100)
        #expect(RetentionChart.bucket(atPlotPosition: 75, rtl: true) == 25)
        #expect(RetentionChart.bucket(atPlotPosition: 100, rtl: true) == 0)
    }
}
