import Foundation
import Testing

@testable import AUNCoreBridge

/// Every call of the signed-in viewer's engagement and library services: method, path, body, the answer's decoding,
/// and the refusal codes the screens show.
struct ViewerActionsServiceTests {
    private let base = URL(string: "https://videos.api.qa.alummahnow.net")!

    private struct SignedIn: AuthSessionProviding {
        func accessToken() async throws -> String? { "tok_viewer" }
        func currentUserID() async throws -> String? { "user-1" }
    }

    /// Requests in order, as `METHOD /path?query` with the JSON body.
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(String, [String: Any]?, String?)] = []

        func add(_ request: URLRequest) {
            let body = StubURLProtocol.body(of: request)
            let json = body.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            let query = request.url?.query().map { "?\($0)" } ?? ""
            let line = "\(request.httpMethod ?? "") \(request.url?.path() ?? "")\(query)"
            lock.withLock { entries.append((line, json, request.value(forHTTPHeaderField: "Authorization"))) }
        }

        var lines: [String] { lock.withLock { entries.map(\.0) } }
        var bodies: [[String: Any]?] { lock.withLock { entries.map(\.1) } }
        var bearers: [String?] { lock.withLock { entries.map(\.2) } }
    }

    private func session(_ log: Log, status: Int = 200, _ reply: @escaping @Sendable (String) -> String = { _ in "{}" })
        -> URLSession
    {
        StubURLProtocol.session { request in
            log.add(request)
            return (status, [:], Data(reply(log.lines.last ?? "").utf8))
        }
    }

    private func engagement(
        _ log: Log, status: Int = 200, auth: any AuthSessionProviding = SignedIn(),
        _ reply: @escaping @Sendable (String) -> String = { _ in "{}" }
    ) -> NativeEngagementService {
        NativeEngagementService(baseURL: base, auth: auth, session: session(log, status: status, reply))
    }

    private func library(_ log: Log, status: Int = 200, _ reply: @escaping @Sendable (String) -> String = { _ in "{}" })
        -> NativeLibraryService
    {
        NativeLibraryService(baseURL: base, auth: SignedIn(), session: session(log, status: status, reply))
    }

    // MARK: Engagement

    @Test func actingChannelIsSentOnLike() async throws {
        let services = ViewerAccountServices.fixtures(signedIn: true)
        try await services.accounts.setActiveChannel("channel-1")
        let session = StubURLProtocol.session { request in
            #expect(request.value(forHTTPHeaderField: "channelId") == "channel-1")
            return (200, [:], Data("{}".utf8))
        }
        let engagement = NativeEngagementService(
            baseURL: base, auth: AccountAuthSession(accounts: services.accounts), session: session)
        try await engagement.setLiked(true, videoID: "video-1")
    }

    @Test func likeReadsTheViewersOwnLikeAndCount() async throws {
        let log = Log()
        let service = engagement(log) { _ in
            #"{"success":true,"result":{"id":"v1","likes":[{"userId":"user-2"},{"userId":"user-1"}],"likesCount":7}}"#
        }
        let state = try await service.engagement(videoID: "v1")
        #expect(state == VideoEngagement(isLiked: true, likesCount: 7))
        #expect(log.lines == ["GET /api/videos/v1"])
        #expect(log.bearers == ["Bearer tok_viewer"])
    }

    @Test func aGuestReadsTheCountWithoutAToken() async throws {
        let log = Log()
        let service = engagement(log, auth: GuestAuthSession()) { _ in #"{"likes":[{"userId":"user-1"}],"likesCount":1}"# }
        let state = try await service.engagement(videoID: "v1")
        #expect(state == VideoEngagement(isLiked: false, likesCount: 1))
        #expect(log.bearers == [nil])
    }

    @Test func likeAndUnlikePostAndDelete() async throws {
        let log = Log()
        let service = engagement(log)
        try await service.setLiked(true, videoID: "v1")
        try await service.setLiked(false, videoID: "v1")
        #expect(log.lines == ["POST /api/videos/v1/likes", "DELETE /api/videos/v1/likes"])
    }

    @Test func writesWithoutASessionSendNothing() async throws {
        let log = Log()
        let service = engagement(log, auth: GuestAuthSession())
        await #expect(throws: CoreError.signInRequired) { try await service.setLiked(true, videoID: "v1") }
        #expect(log.lines.isEmpty)
    }

    private struct FailedRefresh: AuthSessionProviding {
        let error: any Error
        func accessToken() async throws -> String? { throw error }
    }

    @Test(arguments: [CoreError.offline, .forbidden])
    func failedTokenRefreshPreservesItsError(error: CoreError) async {
        let log = Log()
        let service = engagement(log, auth: FailedRefresh(error: error))
        await #expect(throws: error) { try await service.setLiked(true, videoID: "v1") }
        #expect(log.lines.isEmpty)
    }

    @Test func cancelledTokenRefreshIsCancelled() async {
        for error: any Error in [CancellationError(), URLError(.cancelled)] {
            let service = engagement(Log(), auth: FailedRefresh(error: error))
            await #expect(throws: CoreError.cancelled) { try await service.setLiked(true, videoID: "v1") }
        }
    }

    @Test func malformedEnvelopesDoNotDecodeAsEmptyLikes() async {
        for body in [#"{"result":42}"#, #"{"data":null}"#, #"{"result":[],"data":{}}"#] {
            let service = engagement(Log()) { _ in body }
            await #expect(throws: CoreError.decoding) { _ = try await service.engagement(videoID: "v1") }
        }
    }

    @Test func upgradeRefusalHidesEntryPoint() async throws {
        let service = engagement(Log(), status: 402) { _ in #"{"code":"upgrade_required"}"# }
        let error = try await #require(throws: CoreError.self) { try await service.setLiked(true, videoID: "v1") }
        #expect(error.hidesEntryPoint)
    }

    @Test func channelCardDecodesThePublicView() async throws {
        let log = Log()
        let service = engagement(log) { _ in
            #"{"id":"ch1","name":"Al Ummah Now","nameLocalized":{"ar":"الأمة الآن"},"avatarUrl":"https://cdn.example/a.png","subscribersCount":42}"#
        }
        let channel = try await service.channel(id: "ch1")
        #expect(channel.displayName(.ar) == "الأمة الآن")
        #expect(channel.subscribersCount == 42)
        #expect(channel.avatarURL?.absoluteString == "https://cdn.example/a.png")
        #expect(log.lines == ["GET /api/channels/ch1"])
    }

    @Test func subscribeStatusAndToggle() async throws {
        let log = Log()
        let service = engagement(log) { line in
            line.hasPrefix("DELETE")
                ? #"{"success":true,"result":{"channelId":"ch1","isSubscribed":false,"subscriberCount":41}}"#
                : #"{"success":true,"result":{"channelId":"ch1","isSubscribed":true,"subscriberCount":42}}"#
        }
        #expect(try await service.subscription(channelID: "ch1").isSubscribed)
        #expect(try await service.setSubscribed(true, channelID: "ch1").subscriberCount == 42)
        #expect(try await service.setSubscribed(false, channelID: "ch1").isSubscribed == false)
        #expect(
            log.lines == [
                "GET /api/channels/ch1/subscriptions/status", "POST /api/channels/ch1/subscriptions",
                "DELETE /api/channels/ch1/subscriptions",
            ])
    }

    @Test func bellReadsAndWritesTheLevel() async throws {
        let log = Log()
        let service = engagement(log) { _ in #"{"success":true,"result":{"bell":"all","subscribed":true}}"# }
        #expect(try await service.bell(channelID: "ch1") == .all)
        try await service.setBell(.none, channelID: "ch1")
        #expect(log.lines == ["GET /api/notifications/channels/ch1/bell", "PUT /api/notifications/channels/ch1/bell"])
        #expect(log.bodies.last??["bell"] as? String == "none")
    }

    @Test func bellOfAChannelNotSubscribedIsRefusedWithItsCode() async throws {
        let log = Log()
        let service = engagement(log, status: 409) { _ in #"{"success":false,"code":"not_subscribed"}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.notSubscribed))) {
            try await service.setBell(.all, channelID: "ch1")
        }
    }

    @Test func reportSendsTheWebsFieldsAndTrimsTheDetails() async throws {
        let log = Log()
        let service = engagement(log)
        try await service.report(.video, id: "v1", reason: .misinformation, details: "  wrong date  ")
        try await service.report(.channel, id: "ch1", reason: .spam, details: "   ")
        #expect(log.lines == ["POST /api/moderation/reports", "POST /api/moderation/reports"])
        let first = try #require(log.bodies[0])
        #expect(first["entityType"] as? String == "video")
        #expect(first["entityId"] as? String == "v1")
        #expect(first["reason"] as? String == "misinformation")
        #expect(first["description"] as? String == "wrong date")
        #expect(log.bodies[1]?["description"] == nil)
    }

    @Test func aSecondReportIsAlreadyReported() async throws {
        let log = Log()
        let service = engagement(log, status: 409) { _ in #"{"success":false,"error":"You have already reported this"}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.alreadyReported))) {
            try await service.report(.video, id: "v1", reason: .spam, details: nil)
        }
    }

    @Test func accountAndRateRefusalsKeepTheirCodeAndWait() async throws {
        let log = Log()
        let banned = engagement(log, status: 403) { _ in #"{"success":false,"code":"videos_banned"}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.banned))) {
            try await banned.setLiked(true, videoID: "v1")
        }
        let limited = engagement(log, status: 429) { _ in #"{"success":false,"code":"rate_limited","retryAfter":12}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.rateLimited, retryAfter: 12))) {
            try await limited.setLiked(true, videoID: "v1")
        }
        let off = engagement(log, status: 404) { _ in #"{"success":false,"code":"feature_off"}"# }
        await #expect(throws: CoreError.featureOff) { try await off.setLiked(true, videoID: "v1") }
        let expired = engagement(log, status: 401) { _ in #"{"success":false,"code":"unauthorized"}"# }
        await #expect(throws: CoreError.signInRequired) { try await expired.setLiked(true, videoID: "v1") }
    }

    @Test func unsafeIDsAreNeverSent() async throws {
        let log = Log()
        let service = engagement(log)
        await #expect(throws: CoreError.notFound) { try await service.setLiked(true, videoID: "../admin") }
        #expect(log.lines.isEmpty)
    }

    // MARK: Library

    @Test func playlistsListMineAndCreate() async throws {
        let log = Log()
        let service = library(log) { line in
            line.hasPrefix("POST")
                ? #"{"success":true,"result":{"id":"p2","title":"New","visibility":"unlisted","videos":[]}}"#
                : #"{"cursor":"c2","limit":50,"data":[{"id":"p1","title":"Friday","isPublic":true,"videos":["v1","v2"]}]}"#
        }
        let page = try await service.playlists(cursor: nil)
        #expect(page.items.first?.videoIDs == ["v1", "v2"])
        #expect(page.items.first?.visibility == .public)
        #expect(page.next == "c2")
        let created = try await service.createPlaylist(title: "  New  ", visibility: .unlisted)
        #expect(created.visibility == .unlisted)
        #expect(log.lines == ["GET /api/playlists?mine=true&limit=50", "POST /api/playlists"])
        #expect(log.bodies[1]?["title"] as? String == "New")
        #expect(log.bodies[1]?["isPublic"] as? Bool == false)
        await #expect(throws: CoreError.invalid("title")) {
            _ = try await service.createPlaylist(title: " ", visibility: .private)
        }
    }

    @Test func playlistEditsUseTheWebsRoutes() async throws {
        let log = Log()
        let service = library(log)
        try await service.updatePlaylist(id: "p1", title: String(repeating: "👩🏽‍💻", count: 100), visibility: .public)
        try await service.add(videoID: "v3", toPlaylist: "p1")
        try await service.remove(videoID: "v3", fromPlaylist: "p1")
        try await service.reorder(playlist: "p1", videoIDs: ["v2", "v1"])
        try await service.deletePlaylist(id: "p1")
        #expect(
            log.lines == [
                "PATCH /api/playlists/p1", "POST /api/playlists/p1/videos", "DELETE /api/playlists/p1/videos/v3",
                "PUT /api/playlists/p1/videos/order", "DELETE /api/playlists/p1",
            ])
        #expect((log.bodies[0]?["title"] as? String)?.unicodeScalars.count == 150)
        #expect(log.bodies[1]?["videoId"] as? String == "v3")
        #expect(log.bodies[3]?["videoIds"] as? [String] == ["v2", "v1"])
    }

    @Test func playlistVideosAskForTheExpandedList() async throws {
        let log = Log()
        let service = library(log) { _ in
            #"{"id":"p1","title":"Friday","videos":["v1"],"videoItems":[{"id":"v1","title":"One"},{"bad":true}]}"#
        }
        let videos = try await service.playlistVideos(id: "p1")
        #expect(videos.map(\.id) == ["v1"])
        #expect(log.lines == ["GET /api/playlists/p1?includeVideos=true"])
    }

    @Test func watchLaterListsChecksAndToggles() async throws {
        let log = Log()
        let service = library(log) { line in
            if line.hasPrefix("GET /api/library/watch-later/") { return #"{"success":true,"result":{"saved":true}}"# }
            return #"{"success":true,"result":{"playlistId":"wl","total":1,"items":[{"id":"v1","title":"One"}],"nextCursor":""}}"#
        }
        let page = try await service.watchLater(cursor: nil)
        #expect(page.items.map(\.id) == ["v1"])
        #expect(page.next == nil)
        #expect(try await service.isInWatchLater(videoID: "v1"))
        try await service.setWatchLater(true, videoID: "v1")
        try await service.setWatchLater(false, videoID: "v1")
        #expect(
            log.lines == [
                "GET /api/library/watch-later?limit=50", "GET /api/library/watch-later/v1", "POST /api/library/watch-later",
                "DELETE /api/library/watch-later/v1",
            ])
        #expect(log.bodies[2]?["videoId"] as? String == "v1")
    }

    @Test func aFullWatchLaterKeepsItsCode() async throws {
        let log = Log()
        let service = library(log, status: 409) { _ in #"{"success":false,"code":"watch_later_full"}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.watchLaterFull))) {
            try await service.setWatchLater(true, videoID: "v1")
        }
    }

    @Test func historyListsRemovesClearsPausesAndRecords() async throws {
        let log = Log()
        let service = library(log) { line in
            if line.hasPrefix("GET /api/watch-history/settings") { return #"{"paused":true}"# }
            return #"{"entries":[{"videoId":"v1","videoTitle":"One","lastWatchedAt":"2026-12-14T10:00:00.000Z","#
                + #""percentageWatched":40}],"total":1,"hasMore":true,"cursor":"n2"}"#
        }
        let page = try await service.history(cursor: "")
        #expect(page.items.first?.title == "One")
        #expect(page.items.first?.lastWatchedAt != nil)
        #expect(page.next == "n2")
        try await service.removeFromHistory(videoID: "v1")
        try await service.clearHistory()
        #expect(try await service.isHistoryPaused())
        try await service.setHistoryPaused(false)
        try await service.recordWatch(videoID: "v1", durationSeconds: 600, progressSeconds: 30)
        try await service.recordWatch(videoID: "v1", durationSeconds: 0, progressSeconds: 30)
        #expect(
            log.lines == [
                "GET /api/watch-history?limit=50&sort=newest", "DELETE /api/watch-history/v1", "DELETE /api/watch-history",
                "GET /api/watch-history/settings", "PUT /api/watch-history/settings", "POST /api/watch-history",
            ])
        #expect(log.bodies[4]?["paused"] as? Bool == false)
        #expect(log.bodies[5]?["duration"] as? Double == 600)
        #expect(log.bodies[5]?["progress"] as? Double == 30)
    }

    @Test func likedAndSubscriptionsPage() async throws {
        let log = Log()
        let service = library(log) { line in
            if line.hasPrefix("GET /api/profile") {
                return #"{"data":[{"id":"ch1","name":"Al Ummah Now"}],"total":51,"page":1,"pageSize":50}"#
            }
            return #"{"success":true,"result":{"items":[{"id":"v2","title":"Two"}],"nextCursor":"c3","total":2}}"#
        }
        let liked = try await service.liked(cursor: "")
        #expect(liked.items.map(\.id) == ["v2"])
        #expect(liked.next == "c3")
        let subscriptions = try await service.subscriptions(page: 1)
        #expect(subscriptions.items.map(\.id) == ["ch1"])
        #expect(subscriptions.next == "2")
        #expect(log.lines == ["GET /api/library/liked?limit=50", "GET /api/profile/subscriptions?page=1&pageSize=50"])
    }

    // MARK: Fixture store

    @Test func theFixtureStoreKeepsLikesAndSubscriptionsInTheLibrary() async throws {
        let store = FixtureViewerService()
        let video = FixtureCatalogService.videos[0].id
        let before = await store.engagement(videoID: video).likesCount
        try await store.setLiked(true, videoID: video)
        #expect(await store.engagement(videoID: video) == VideoEngagement(isLiked: true, likesCount: before + 1))
        #expect(await store.liked(cursor: nil).items.map(\.id) == [video])
        _ = try await store.setSubscribed(true, channelID: "fixture-channel")
        #expect(await store.bell(channelID: "fixture-channel") == .highlights)
        #expect(await store.subscriptions(page: 1).items.map(\.id) == ["fixture-channel"])
        try await store.setHistoryPaused(true)
        try await store.recordWatch(videoID: FixtureCatalogService.videos[4].id, durationSeconds: 60, progressSeconds: 5)
        #expect(await store.history(cursor: nil).items.count == 3)
        try await store.report(.video, id: video, reason: .spam, details: nil)
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.alreadyReported))) {
            try await store.report(.video, id: video, reason: .spam, details: nil)
        }
    }
}
