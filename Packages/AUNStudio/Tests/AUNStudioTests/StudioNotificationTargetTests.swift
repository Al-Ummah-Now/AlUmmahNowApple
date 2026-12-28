import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// Where each notification the server can send leads in Studio (the routes are those of the server's own
/// `notification-routes.test.ts`), and that a tap gets there.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct StudioNotificationTargetTests {
    private typealias Item = OpenedNotification.Item
    private let site = AppEnvironment.qa.webBaseURL
    private let channel = "fixture-channel"

    struct Route: Sendable, CustomTestStringConvertible {
        let key: String
        let action: String
        let place: StudioNotificationTarget.Place?
        var testDescription: String { "\(key) \(action)" }

        init(_ key: String, _ action: String, _ place: StudioNotificationTarget.Place? = nil) {
            (self.key, self.action, self.place) = (key, action, place)
        }
    }

    nonisolated static let routes = [
        Route("collaborationInvited", "/studio/collaborations/col_1", .collaboration("col_1")),
        Route("collaborationAccepted", "/studio/video/v1/edit", .video("v1")),
        Route("collaborationAccepted", "/studio/c1/content/live/s1", .live(channelID: "c1", streamID: "s1")),
        Route("collaborationInvited", "/studio/collaborations"),
        Route("newVideo", "/video/v1"), Route("newComment", "/video/v1"), Route("commentReply", "/video/v1"),
        Route("commentReply", "/post/p1"), Route("newPost", "/post/p1"), Route("liveStarted", "/live/s1"),
        Route("liveSoon", "/live/s1"), Route("premiereCancelled", "/live/s1"),
        Route("premiereCancelled", "/studio/c1/content/live"), Route("newSubscriber", "/channels/c1"),
        Route("uploadReady", "/video/v1", .video("v1")), Route("uploadFailed", "/video/v1/edit", .video("v1")),
        Route("accountWarning", "/community-guidelines"),
        Route("reviewApproved", "/studio/video/v1/edit", .video("v1")),
        Route("reviewRejected", "/studio/c1/content/live/s1", .live(channelID: "c1", streamID: "s1")),
        Route("reviewRejected", "/studio", .section(StudioLink(section: .home))),
        Route("reviewApproved", "/studio/c1/content/posts"), Route("reviewNeeded", "/moderation/review/r1"),
        Route("postCommentHeld", "/studio/c1/comments?tab=held", .section(StudioLink(channelID: "c1", section: .home))),
        Route("videoCommentHeld", "/studio/c1/comments?tab=held", .section(StudioLink(channelID: "c1", section: .home))),
        Route("commentEditHeld", "/studio/c1/comments?tab=held", .section(StudioLink(channelID: "c1", section: .home))),
        Route("youtubeImportFinished", "/studio/c1/content/youtube?import=i1"),
        Route("channelInviteReceived", "/settings/channel-invites", .invitations),
        Route("channelInviteAccepted", "/settings/channel/c1/team", .section(StudioLink(channelID: "c1", section: .permissions))),
        Route("channelMemberLeft", "/settings/channel/c1/team", .section(StudioLink(channelID: "c1", section: .permissions))),
        Route("channelRoleChanged", "/studio/c1", .section(StudioLink(channelID: "c1", section: .home))),
        Route("channelRoleChanged", "/settings/channel/c1/team", .section(StudioLink(channelID: "c1", section: .permissions))),
        Route("channelMemberRemoved", "/channels/c1"), Route("tierRequestApproved", "/upgrade"),
        Route("tierRequestDeclined", "/upgrade"), Route("tierRequestReceived", "/upgrade"), Route("tierChanged", "/upgrade"),
        Route("channelMovedIn", "/channels/c1"), Route("channelMovedOutByTeam", "/channels/c1"),
        Route("channelMovedOutByTeamWithReason", "/channels/c1"), Route("channelHandleChangedByTeam", "/channels/c1"),
        Route("channelDesignResetByTeam", "/studio/c1/customisation/design"),
        Route("channelMoveOffered", "/channel-moves/o1"), Route("channelMoveAccepted", "/channel-moves/o1"),
        Route("channelMoveDeclined", "/channel-moves/o1"), Route("channelMoveCancelled", "/channel-moves/o1"),
        Route("channelMoveStopped", "/channel-moves/o1"),
        // Other addresses of Studio's own pages.
        Route("other", "/studio/c1/content/live", .section(StudioLink(channelID: "c1", section: .live))),
        Route("other", "/studio/c1/content/videos/v1/edit", .video("v1")),
        Route("other", "/ar/studio/c1/content/videos", .section(StudioLink(channelID: "c1", section: .content))),
        Route("other", "/studio/c1/site"),
        // This device's own notifications about an upload.
        Route("other", "/upload", .section(StudioLink(section: .upload))),
    ]

    @Test(arguments: routes, AppLanguage.allCases)
    func everyKeyLeadsToAScreenOrItsPage(route: Route, language: AppLanguage) throws {
        let target = try #require(
            StudioNotificationTarget(Item(action: route.action, key: route.key), site: site, language: language))
        #expect(target.place == route.place)
        let path = route.action.replacingOccurrences(of: "/ar/", with: "/")
        #expect(target.page.absoluteString == "https://\(site.host()!)/\(language.rawValue)\(path)")
    }

    @Test(arguments: ["", "studio", "//evil.test/studio", "https://evil.test/studio", "/studio/%2E%2E/content", "/\\evil.test"])
    func anythingElseOpensNothing(action: String) {
        #expect(StudioNotificationTarget(Item(action: action), site: site, language: .en) == nil)
    }

    // MARK: Opening

    private func start(_ featuresOff: Set<String> = []) async -> StudioSession {
        let session = StudioSession(
            services: .fixtures(signedIn: true, featuresOff: featuresOff), authenticator: FixtureWebAuthenticator(),
            defaults: UserDefaults(suiteName: "studio-notifications-\(UUID().uuidString)")!)
        await session.start()
        return session
    }

    /// Opens a notification and answers with the page that went to the browser, if one did.
    private func open(
        _ action: String, key: String? = nil, in session: StudioSession, _ window: StudioWindowState,
        language: AppLanguage = .en
    ) async -> String? {
        var pages: [URL] = []
        await window.open(Item(action: action, key: key), in: session, language: language) { pages.append($0) }
        #expect(pages.count < 2)
        return pages.first?.path()
    }

    private func use(_ id: String, in session: StudioSession) async throws {
        await session.select(try #require(session.channels.first { $0.id == id }))
        #expect(session.channel?.id == id)
    }

    @Test(arguments: [
        ("/studio/video/fixture-content-2/edit", "reviewApproved"), ("/video/fixture-content-2", "uploadReady"),
        ("/video/fixture-content-2/edit", "uploadFailed"),
    ])
    func aVideoOpensInItsEditorInItsOwnChannel(action: String, key: String) async throws {
        let (session, window) = (await start(), StudioWindowState())
        try await use("fixture-channel-2", in: session)
        #expect(await open(action, key: key, in: session, window) == nil)
        #expect(session.channel?.id == channel)
        #expect(window.linkedSection == .content)
        #expect(window.takeContent(for: channel)?.video?.id == "fixture-content-2")
    }

    @Test func aLiveStreamOpensInItsOwnChannelOnce() async throws {
        let (session, window) = (await start(), StudioWindowState())
        try await use("fixture-channel-2", in: session)
        #expect(await open("/studio/\(channel)/content/live/fixture-live-adhkar", in: session, window) == nil)
        #expect(session.channel?.id == channel)
        #expect(window.linkedSection == .live)
        #expect(window.takeStream(for: "fixture-channel-2") == nil)
        #expect(window.takeStream(for: channel)?.stream.id == "fixture-live-adhkar")
        #expect(window.takeStream(for: channel) == nil)
    }

    @Test func aTeamPageOpensInItsOwnChannelAndInvitationsOverIt() async throws {
        let (session, window) = (await start(), StudioWindowState())
        try await use("fixture-channel-2", in: session)
        #expect(await open("/settings/channel/\(channel)/team", in: session, window) == nil)
        #expect(session.channel?.id == channel)
        #expect(window.linkedSection == .permissions)
        #expect(await open("/settings/channel-invites", in: session, window) == nil)
        #expect(window.teamSheet == .invitations)
    }

    /// With the feature off the invitation has no page here, so the site opens.
    @Test func anInvitationOpensOnTheSiteWhileCollaborationsAreOff() async {
        let (session, window) = (await start(["collaborations"]), StudioWindowState())
        #expect(
            await open("/studio/collaborations/fixture-invited-1", in: session, window)
                == "/en/studio/collaborations/fixture-invited-1")
    }

    @Test func anInvitationIsHandedToItsChannelOnce() async throws {
        let (session, window) = (await start(), StudioWindowState())
        await window.openCollaboration("col_1", of: channel, in: session)
        #expect(window.linkedSection == .content)
        #expect(window.takeCollaboration(for: "fixture-channel-2") == nil)
        #expect(window.takeCollaboration(for: channel) == "col_1")
        #expect(window.takeCollaboration(for: channel) == nil)
    }

    /// Someone else's channel, a role without the page, a video or a stream that is gone: never another channel's page.
    @Test(arguments: [
        "/studio/gone", "/studio/gone/content/live/fixture-live-adhkar", "/settings/channel/gone/team",
        "/settings/channel/fixture-channel-3/team", "/studio/video/gone/edit", "/studio/fixture-channel/content/live/gone",
        "/studio/fixture-channel-3/content", "/studio/fixture-channel/customisation/design", "/upgrade",
    ])
    func whatStudioCannotShowOpensOnTheSite(action: String) async {
        for language in AppLanguage.allCases {
            let (session, window) = (await start(), StudioWindowState())
            #expect(await open(action, in: session, window, language: language) == "/\(language.rawValue)\(action)")
            #expect(window.linkSerial == 0)
        }
    }

    @Test func aFeatureThatIsOffOpensOnTheSite() async {
        let (session, window) = (await start(["live"]), StudioWindowState())
        let action = "/studio/\(channel)/content/live/fixture-live-adhkar"
        #expect(await open(action, in: session, window) == "/en\(action)")
    }

    /// Another link replaces a stream nobody took.
    @Test func aNewerLinkForgetsTheStream() async {
        let (session, window) = (await start(), StudioWindowState())
        _ = await open("/studio/\(channel)/content/live/fixture-live-adhkar", in: session, window)
        await window.open(StudioLink(section: .home), in: session)
        #expect(window.takeStream(for: channel) == nil)
    }

    /// The bell's list and the accounts close first: nothing opens over them.
    @Test func openSheetsClose() async {
        let (session, window) = (await start(), StudioWindowState())
        (window.inboxOpen, window.accountsShown, window.teamSheet) = (true, true, .permissions)
        #expect(await open("/studio/\(channel)", in: session, window) == nil)
        #expect(!window.inboxOpen && !window.accountsShown && window.teamSheet == nil)
    }
}
