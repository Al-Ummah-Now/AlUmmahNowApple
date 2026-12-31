import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

/// Where each notification the server sends leads (`actionUrl` in api-videos and the processor, `url` in a push).
@MainActor
struct ViewerNotificationTargetTests {
    private let site = URL(string: "https://videos.test/")!

    private func target(_ action: String, _ language: AppLanguage = .en) -> ViewerNotificationTarget? {
        ViewerNotificationTarget(action: action, site: site, language: language)
    }

    @Test(arguments: [
        ("/video/v1", ViewerDestination.video("v1")),  // newVideo, newComment, uploadReady
        ("/shorts/s1", .short(ShortsQueue(id: "s1"))),
        ("/live/s1", .live("s1")),  // liveStarted, liveSoon, premiereCancelled
        ("/post/p1", .post("p1")),  // newPost, commentReply on a post
        ("/channels/c1", .channel("c1")),  // newSubscriber, roles and moves
        ("/channels/c1?tab=community", .channelPosts("c1")),  // commentReply on a post, before /post
        ("/channel/c1", .channel("c1")),  // newSubscriber, before /channels
        ("/channel/c1/community", .channelPosts("c1")),
        ("/ar/video/v1", .video("v1")),
    ])
    func whatTheAppHasAScreenForOpensThere(action: String, destination: ViewerDestination) {
        #expect(target(action) == .screen(destination))
    }

    @Test(arguments: [
        "/settings/channel-invites", "/settings/channel/c1/team", "/community-guidelines", "/upgrade", "/channel-moves/o1",
        "/video/v1/edit", "/studio/video/v1/edit", "/studio/c1", "/studio/c1/content/live/s1",
        "/studio/c1/content/youtube?import=i1", "/moderation/review/r1",
    ])
    func theRestOpensItsPageOnTheSiteInTheAppsLanguage(action: String) {
        #expect(target(action) == .page(URL(string: "https://videos.test/en" + action)!))
        #expect(target(action, .ar) == .page(URL(string: "https://videos.test/ar" + action)!))
    }

    @Test(arguments: ["", "video/v1", "//evil.test/video/v1", "https://evil.test/video/v1", "/\\evil.test", "/video/%2E%2E"])
    func anythingElseOpensNothing(action: String) {
        #expect(target(action) == nil)
    }

    /// The payload of `apps/processor/src/push/senders/apns.ts`.
    @Test func aPushCarriesItsPathAndItsRow() throws {
        let payload = #"""
            {"aps":{"alert":{"loc-key":"notification.newPost","loc-args":["Noor","Salam"]},"thread-id":"posts",
            "sound":"default"},"notificationId":"n1","key":"newPost","params":{"channelName":"Noor","postExcerpt":"Salam"},
            "url":"/post/p1"}
            """#
        let info = try #require(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        let item = try #require(OpenedNotification.Item(userInfo: info))
        #expect(item == .init(action: "/post/p1", id: "n1", key: "newPost"))
        #expect(OpenedNotification.Item(userInfo: ["aps": ["content-available": 1]]) == nil)

        // Kept until the window is there, and opened once.
        let opened = OpenedNotification()
        opened.open(item)
        #expect(opened.take() == item)
        #expect(opened.take() == nil)
    }

    @MainActor @Test(arguments: AppLanguage.allCases)
    func aScreenOpensInTheAppAndAPageInTheBrowser(language: AppLanguage) {
        var screens: [ViewerDestination] = []
        var pages: [String] = []
        for action in ["/post/p1", "/moderation/review/r1", "https://evil.test/post/p1"] {
            ViewerNotificationTarget.open(
                action, site: URL(string: "https://videos.test")!, language: language, screen: { screens.append($0) },
                page: { pages.append($0.absoluteString) })
        }
        #expect(screens == [.post("p1")])
        #expect(pages == ["https://videos.test/\(language.rawValue)/moderation/review/r1"])
    }

    #if os(iOS) || os(macOS)
        private func actions(_ community: any CommunityServicing) -> ViewerActions {
            let store = FixtureViewerService()
            return ViewerActions(engagement: store, library: store, community: community, isSignedIn: { true }, signIn: {})
        }

        @Test func aPostIsFoundByItsIDOrSaysItWasNot() async {
            let community = FixtureCommunityService()
            let there = ViewerPostModel(id: "post-2", actions: actions(community))
            await there.load()
            #expect(there.phase == .found(channelID: "fixture-channel"))
            let gone = ViewerPostModel(id: "nope", actions: actions(community))
            await gone.load()
            #expect(gone.phase == .missing)
            #expect(ViewerPostModel.isMissing(.forbidden) && ViewerPostModel.isMissing(.featureOff))
            #expect(!ViewerPostModel.isMissing(.offline) && !ViewerPostModel.isMissing(.http(status: 500)))
        }

        @Test func aPostDeletedOnItsOwnPageLeavesIt() async throws {
            let community = FixtureCommunityService()
            let actions = actions(community)
            let page = ChannelPageModel(channelID: "fixture-channel", actions: actions, tab: .posts, postID: "post-2")
            await page.loadPosts()
            let post = try #require(page.posts.first)
            await community.deletePost(post)
            await page.loadPosts()
            #expect(page.posts.isEmpty && page.postsPhase == .loaded)
        }
    #endif
}
