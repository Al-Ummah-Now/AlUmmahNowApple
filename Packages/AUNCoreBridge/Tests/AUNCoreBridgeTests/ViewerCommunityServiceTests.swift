import Foundation
import Testing

@testable import AUNCoreBridge

/// Every call of comments, community posts and live chat writes: method, path, body, decoding and refusal codes.
struct ViewerCommunityServiceTests {
    private let base = URL(string: "https://videos.api.qa.alummahnow.net")!
    typealias Log = ViewerActionsServiceTests.Log

    private struct SignedIn: AuthSessionProviding {
        func accessToken() async throws -> String? { "tok_viewer" }
        func currentUserID() async throws -> String? { "user-1" }
    }

    private func session(_ log: Log, status: Int = 200, _ reply: @escaping @Sendable (String) -> String = { _ in "{}" })
        -> URLSession
    {
        StubURLProtocol.session { request in
            log.add(request)
            return (status, [:], Data(reply(log.lines.last ?? "").utf8))
        }
    }

    private func comments(
        _ log: Log, status: Int = 200, auth: any AuthSessionProviding = SignedIn(),
        _ reply: @escaping @Sendable (String) -> String = { _ in "{}" }
    ) -> NativeVideoCommentsService {
        NativeVideoCommentsService(videoID: "v1", baseURL: base, auth: auth, session: session(log, status: status, reply))
    }

    private func community(
        _ log: Log, status: Int = 200, _ reply: @escaping @Sendable (String) -> String = { _ in "{}" }
    ) -> NativeCommunityService {
        NativeCommunityService(baseURL: base, auth: SignedIn(), session: session(log, status: status, reply))
    }

    @Test func postLifecycleUsesSelectedChannel() async throws {
        let accounts = ViewerAccountServices.fixtures(signedIn: true).accounts
        try await accounts.setActiveChannel("ch1")
        let log = Log()
        let transport = StubURLProtocol.session { request in
            #expect(request.value(forHTTPHeaderField: "channelId") == "ch1")
            log.add(request)
            return (200, [:], Data("{}".utf8))
        }
        let service = NativeCommunityService(baseURL: base, auth: AccountAuthSession(accounts: accounts), session: transport)
        let post = CommunityPost(id: "p1", channelID: "ch1", content: "First", channelName: "Channel")
        try await service.createPost(channelID: "ch1", content: "First")
        try await service.editPost(post, content: "Updated")
        try await service.deletePost(post)
        #expect(
            log.lines == [
                "POST /api/community/channels/ch1/posts", "PUT /api/community/channels/ch1/posts/p1",
                "DELETE /api/community/channels/ch1/posts/p1",
            ])
        #expect(log.bodies[0]?["type"] as? String == "text")
        #expect(log.bodies[1]?["content"] as? String == "Updated")
    }

    private func chat(_ log: Log, status: Int = 200, _ reply: @escaping @Sendable (String) -> String = { _ in "{}" })
        -> NativeLiveChatService
    {
        NativeLiveChatService(baseURL: base, auth: SignedIn(), session: session(log, status: status, reply))
    }

    private static let comment = """
        {"id":"c1","videoId":"v1","userId":"user-2","channelId":null,"text":"Hello","dateCreated":"2026-12-01T10:00:00.000Z",
        "likesCount":3,"repliesCount":2,"isEdited":false,"isDeleted":false,"isPinned":true,"isLiked":true,"isHeld":false,
        "parentCommentId":null,"author":{"userId":"user-2","channelId":null,"displayName":"Amina",
        "displayNameLocalized":{"en":"Amina","ar":"أمينة"},"avatarUrl":"https://cdn.example/a.jpg","handle":"amina"}}
        """

    // MARK: Video comments

    @Test func listsCommentsInOrderWithTheirSettingAndCursor() async throws {
        let log = Log()
        let service = comments(log) { _ in
            #"{"success":true,"result":{"comments":[\#(Self.comment),{"id":"gone","isDeleted":true}],"nextCursor":"n2","total":9,"sort":"top","commentSettings":"held"}}"#
        }
        let page = try await service.comments(sort: .top, cursor: nil)
        #expect(log.lines == ["GET /api/videos/v1/comments?sort=top&limit=20"])
        #expect(page.comments.map(\.id) == ["c1"])
        #expect(page.next == "n2")
        #expect(page.total == 9)
        #expect(page.setting == .held)
        let first = try #require(page.comments.first)
        #expect(first.author.name(.ar) == "أمينة")
        #expect(first.isLiked && first.isPinned && first.likesCount == 3 && first.repliesCount == 2)
        #expect(first.createdAt != nil)
    }

    @Test func aGuestReadsCommentsWithoutAToken() async throws {
        let log = Log()
        let service = comments(log, auth: GuestAuthSession()) { _ in #"{"result":{"comments":[]}}"# }
        _ = try await service.comments(sort: .newest, cursor: "abc")
        #expect(log.lines == ["GET /api/videos/v1/comments?sort=newest&limit=20&cursor=abc"])
        #expect(log.bearers == [nil])
    }

    @Test func repliesPostEditDeleteAndLike() async throws {
        let log = Log()
        let service = comments(log) { line in
            if line.hasPrefix("GET") { return #"{"result":{"replies":[\#(Self.comment)],"nextCursor":null}}"# }
            if line.hasSuffix("/likes") { return #"{"result":{"commentId":"c1","likesCount":4,"isLiked":true}}"# }
            return #"{"result":{"comment":\#(Self.comment)}}"#
        }
        let replies = try await service.replies(to: "c1", cursor: nil)
        #expect(replies.items.count == 1 && replies.next == nil)
        _ = try await service.post("  Thanks  ", replyTo: "c1")
        _ = try await service.edit("c1", text: "Edited")
        try await service.delete("c1")
        let like = try await service.setLiked(true, commentID: "c1")
        #expect(like == LikeResult(isLiked: true, likesCount: 4))
        _ = try await service.setLiked(false, commentID: "c1")
        #expect(
            log.lines == [
                "GET /api/videos/v1/comments/c1/replies?limit=20", "POST /api/videos/v1/comments",
                "PUT /api/videos/v1/comments/c1", "DELETE /api/videos/v1/comments/c1", "POST /api/videos/v1/comments/c1/likes",
                "DELETE /api/videos/v1/comments/c1/likes",
            ])
        #expect(log.bodies[1]?["text"] as? String == "Thanks")
        #expect(log.bodies[1]?["parentCommentId"] as? String == "c1")
        #expect(log.bodies[2]?["text"] as? String == "Edited")
    }

    @Test func emptyAndTooLongCommentsAreRefusedBeforeSending() async throws {
        let log = Log()
        let service = comments(log)
        await #expect(throws: CoreError.refused(Refusal(code: "empty"))) { try await service.post("   ", replyTo: nil) }
        let long = String(repeating: "a", count: ViewerText.commentLimit + 1)
        await #expect(throws: CoreError.refused(Refusal(code: "too_long"))) { try await service.post(long, replyTo: nil) }
        #expect(log.lines.isEmpty)
    }

    @Test func commentsTurnedOffIsItsOwnRefusal() async throws {
        let log = Log()
        let service = comments(log, status: 403) { _ in #"{"success":false,"code":"comments_disabled"}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.commentsDisabled))) {
            try await service.post("Hi", replyTo: nil)
        }
    }

    /// The server's limit for writing answers with words and no code.
    @Test(arguments: [#"{"success":false,"error":"Too many requests","retryAfter":12}"#, "Too many requests"])
    func tooOftenIsItsOwnRefusal(answer: String) async throws {
        let service = comments(Log(), status: 429) { _ in answer }
        let error = await #expect(throws: CoreError.self) { try await service.post("Hi", replyTo: nil) }
        #expect(error?.refusal?.code == Refusal.rateLimited)
        #expect(error?.refusal?.retryAfter == (answer.contains("12") ? 12 : nil))
    }

    @Test func aGuestCannotWrite() async throws {
        let log = Log()
        let service = comments(log, auth: GuestAuthSession())
        await #expect(throws: CoreError.signInRequired) { try await service.post("Hi", replyTo: nil) }
        #expect(log.lines.isEmpty)
    }

    @Test func anUnsafeIDSendsNothing() async throws {
        let log = Log()
        let service = comments(log)
        await #expect(throws: CoreError.notFound) { try await service.delete("../x") }
        #expect(log.lines.isEmpty)
    }

    // MARK: Community

    private static let post = """
        {"id":"p1","channelId":"ch1","userId":"owner","type":"poll","content":"Which?","images":[{"url":"https://cdn.example/i.jpg","width":800,"height":600},{"bad":1}],
        "poll":{"question":"Which?","options":[{"id":"o1","text":"A","votes":2,"percentage":66.7},
        {"id":"o2","text":"B","votes":1,"percentage":33.3}],"totalVotes":3,"multipleChoice":false},
        "likes":5,"comments":2,"createdAt":"2026-12-01T10:00:00Z","pinned":true,"commentsEnabled":true,"channelName":"Noor",
        "channelNameLocalized":{"en":"Noor","ar":"نور"},"viewerHasLiked":true,"viewerPollVote":["o1"]}
        """

    @Test func listsAChannelsPostsAndVideos() async throws {
        let log = Log()
        let service = community(log) { line in
            if line.contains("/videos") {
                return #"{"cursor":"c2","limit":24,"data":[{"id":"v9","title":"T","status":"published"}]}"#
            }
            return #"{"success":true,"posts":[\#(Self.post)],"pagination":{"page":1,"limit":20,"total":30,"hasNext":true}}"#
        }
        let posts = try await service.posts(channelID: "ch1", page: 1)
        let videos = try await service.channelVideos(channelID: "ch1", cursor: nil)
        #expect(
            log.lines == [
                "GET /api/community/channels/ch1/posts?page=1&limit=20", "GET /api/channels/ch1/videos?sort=latest&limit=24",
            ])
        #expect(posts.next == "2")
        let post = try #require(posts.items.first)
        #expect(post.images.count == 1)
        #expect(post.poll?.options.map(\.id) == ["o1", "o2"])
        #expect(post.viewerHasLiked && post.pinned && post.viewerPollVote == ["o1"])
        #expect(post.displayChannelName(.ar) == "نور")
        #expect(videos.next == "c2")
    }

    @Test func likesAndVotesOnAPost() async throws {
        let log = Log()
        let service = community(log) { line in
            if line.hasSuffix("/like") { return #"{"success":true,"liked":true,"totalLikes":6}"# }
            return
                #"{"success":true,"results":{"totalVotes":4,"options":[{"id":"o1","votes":2,"percentage":50},{"id":"o2","votes":2,"percentage":50}]}}"#
        }
        let post = CommunityPost(
            id: "p1", channelID: "ch1", content: "",
            poll: .init(question: "Q", options: [.init(id: "o1", text: "A"), .init(id: "o2", text: "B")]), likes: 5,
            channelName: "Noor")
        let like = try await service.setLiked(true, post: post)
        #expect(like == LikeResult(isLiked: true, likesCount: 6))
        let poll = try await service.vote(["o2"], post: post)
        #expect(poll.totalVotes == 4)
        #expect(poll.options.map(\.percentage) == [50, 50])
        #expect(poll.options.map(\.text) == ["A", "B"])
        #expect(
            log.lines == ["POST /api/community/channels/ch1/posts/p1/like", "POST /api/community/channels/ch1/posts/p1/vote"])
        #expect(log.bodies[1]?["optionIds"] as? [String] == ["o2"])
    }

    @Test func postCommentsUseContentAndTheirOwnShape() async throws {
        let log = Log()
        let post = CommunityPost(id: "p1", channelID: "ch1", content: "", channelName: "Noor")
        let raw = """
            {"id":"pc1","postId":"p1","userId":"user-2","parentCommentId":null,"content":"Nice & <clear> &amp; <b>kind</b>",
            "userDisplayName":"Omar","likes":2,"repliesCount":0,"isPinned":false,"isEdited":true,"isLikedByViewer":true,
            "status":"published","createdAt":"2026-12-02T10:00:00Z"}
            """
        let service = community(log) { line in
            if line.hasPrefix("GET") {
                return #"{"success":true,"comments":[\#(raw)],"pagination":{"limit":20,"cursor":"k","hasNext":true}}"#
            }
            if line.hasSuffix("/like") { return #"{"success":true,"liked":false,"totalLikes":1}"# }
            return #"{"success":true,"comment":\#(raw)}"#
        }.comments(of: post)
        let page = try await service.comments(sort: .newest, cursor: nil)
        #expect(page.comments.first?.text == "Nice & <clear> &amp; <b>kind</b>")
        #expect(page.comments.first?.isEdited == true)
        #expect(page.next == "k")
        _ = try await service.post("Hi", replyTo: "pc1")
        _ = try await service.edit("pc1", text: "Hey")
        _ = try await service.setLiked(false, commentID: "pc1")
        try await service.delete("pc1")
        #expect(
            log.lines == [
                "GET /api/community/channels/ch1/posts/p1/comments?sortBy=newest&limit=20",
                "POST /api/community/channels/ch1/posts/p1/comments", "PUT /api/community/channels/ch1/posts/p1/comments/pc1",
                "DELETE /api/community/channels/ch1/posts/p1/comments/pc1/like",
                "DELETE /api/community/channels/ch1/posts/p1/comments/pc1",
            ])
        #expect(log.bodies[1]?["content"] as? String == "Hi")
        #expect(log.bodies[1]?["parentCommentId"] as? String == "pc1")
    }

    @Test func aNewTextThatWaitsIsTheWritersAlone() async throws {
        let video = """
            {"success":true,"result":{"comment":{"id":"c1","videoId":"v1","userId":"user-1","text":"New","isEdited":true,
            "isEditHeld":true}}}
            """
        #expect(
            try await comments(Log()) { _ in video }.edit("c1", text: "New")
                == SavedCommentEdit(text: "New", isEdited: true, isEditHeld: true))
        let post = CommunityPost(id: "p1", channelID: "ch1", content: "", channelName: "Noor")
        let saved = #"{"id":"pc1","content":"New","isEdited":true,"isEditHeld":true,"status":"published"}"#
        #expect(
            try await community(Log()) { _ in #"{"success":true,"comment":\#(saved)}"# }.comments(of: post)
                .edit("pc1", text: "New") == SavedCommentEdit(text: "New", isEdited: true, isEditHeld: true))
        let held = #"{"id":"pc2","content":"Waits","isHeld":true,"status":"published"}"#
        let page = try await community(Log()) { _ in #"{"success":true,"comments":[\#(saved),\#(held)]}"# }.comments(of: post)
            .comments(sort: .newest, cursor: nil)
        #expect(page.comments.map(\.isEditHeld) == [true, false])
        #expect(page.comments.map(\.isHeld) == [false, true])
        // Saved, even when the answer says nothing of the comment.
        #expect(try await comments(Log()).edit("c1", text: " New ") == SavedCommentEdit(text: "New"))
    }

    /// The website sends every kind of post as plain text: turning it back again would lose what the person typed.
    @Test(arguments: ["article", "cards", "text", "image", "poll", "quiz", "video", "gif", "link"])
    func aPostsTextIsShownAsTyped(type: String) throws {
        let typed = "Is 2 <x> 3 & 4? &amp; <b>so</b>"
        #expect(CommunityPost(id: "p", channelID: "c", type: type, content: typed, channelName: "N").text == typed)
        let json = try JSONEncoder().encode(["id": "p", "type": type, "content": typed])
        #expect(try JSONDecoder().decode(ViewerSectionPost.self, from: json).text == typed)
    }

    // MARK: Live chat

    @Test func readsWhatTheViewerMayDoInAChat() async throws {
        let log = Log()
        let service = chat(log) { _ in
            #"{"success":true,"result":{"status":"live","chat":{"enabled":true,"replay":false,"slowModeSeconds":30,"#
                + #""subscribersOnly":true,"canPost":true},"canModerate":false,"reminder":{"enabled":false,"count":3,"set":false}}}"#
        }
        let state = try await service.viewerState(streamID: "s1")
        #expect(
            state
                == LiveViewerState(
                    canPost: true, slowModeSeconds: 30, subscribersOnly: true, canModerate: false,
                    reminder: .init(enabled: false, count: 3, isSet: false)))
        #expect(state.gapSeconds == 30)
        #expect(log.lines == ["GET /api/live-streams/s1/state"])
        #expect(LiveViewerState(canModerate: true).gapSeconds == 1)
        #expect(LiveViewerState().gapSeconds == 2)
    }

    @Test func sendsAMessageAndReadsItBack() async throws {
        let log = Log()
        let service = chat(log) { _ in
            #"{"success":true,"result":{"message":{"id":"m1","userId":"user-1","authorName":"Maryam","text":"Salam","offsetMs":0}}}"#
        }
        let message = try await service.send(" Salam ", streamID: "s1")
        #expect(message.id == "m1" && message.text == "Salam")
        #expect(log.lines == ["POST /api/live-streams/s1/chat"])
        #expect(log.bodies.first??["text"] as? String == "Salam")
    }

    @Test func chatRulesAreCheckedBeforeSending() async throws {
        let log = Log()
        let service = chat(log)
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.liveChatEmpty))) {
            try await service.send("  ", streamID: "s1")
        }
        // 500 code points: an emoji of two code points counts twice, as on the server
        let long = String(repeating: "👍🏽", count: 251)
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.liveChatTooLong))) {
            try await service.send(long, streamID: "s1")
        }
        #expect(log.lines.isEmpty)
    }

    @Test func slowModeAndOtherRefusalsKeepTheirCodeAndWait() async throws {
        for (status, code) in [
            (429, Refusal.liveChatSlowMode), (429, Refusal.liveChatDuplicate), (400, Refusal.liveChatLink),
            (400, Refusal.liveChatBlockedWord), (403, Refusal.liveChatSubscribersOnly), (429, Refusal.rateLimited),
            (403, Refusal.banned),
        ] {
            let log = Log()
            let service = chat(log, status: status) { _ in #"{"success":false,"code":"\#(code)","retryAfter":12}"# }
            await #expect(throws: CoreError.refused(Refusal(code: code, retryAfter: 12))) {
                try await service.send("Hi", streamID: "s1")
            }
        }
    }

    @Test func moderatesHeldAndReminders() async throws {
        let log = Log()
        let service = chat(log) { line in
            if line.contains("/held") {
                return #"{"result":{"messages":[{"id":"h1","authorName":"X","text":"held","offsetMs":0},{"bad":true}]}}"#
            }
            return #"{"success":true,"result":{"set":true,"count":43}}"#
        }
        for action in LiveChatAction.allCases { try await service.moderate(action, messageID: "m1", streamID: "s1") }
        let held = try await service.held(streamID: "s1")
        let reminder = try await service.setReminder(true, streamID: "s1")
        _ = try await service.setReminder(false, streamID: "s1")
        #expect(held.map(\.id) == ["h1"])
        #expect(reminder == .init(enabled: true, count: 43, isSet: true))
        #expect(log.lines.prefix(5).allSatisfy { $0 == "POST /api/live-streams/s1/chat/m1/moderate" })
        #expect(log.bodies.prefix(5).map { $0?["action"] as? String } == ["remove", "restore", "pin", "unpin", "block_author"])
        #expect(
            Array(log.lines.suffix(3)) == [
                "GET /api/live-streams/s1/chat/held", "POST /api/live-streams/s1/reminders",
                "DELETE /api/live-streams/s1/reminders",
            ])
    }

    @Test func aTeamMemberCannotBeBlocked() async throws {
        let log = Log()
        let service = chat(log, status: 409) { _ in #"{"success":false,"code":"live_chat_cannot_block"}"# }
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.liveChatCannotBlock))) {
            try await service.moderate(.blockAuthor, messageID: "m1", streamID: "s1")
        }
    }

    // MARK: Terms

    @Test func termsAreKeptPerAccountAndVersion() {
        let defaults = UserDefaults(suiteName: "terms-\(UUID().uuidString)")!
        let terms = DefaultsViewerTerms(defaults: defaults)
        #expect(!terms.hasAccepted(accountID: "a", version: "1"))
        terms.accept(accountID: "a", version: "1")
        #expect(terms.hasAccepted(accountID: "a", version: "1"))
        #expect(!terms.hasAccepted(accountID: "b", version: "1"))
        #expect(!terms.hasAccepted(accountID: "a", version: "2"))
        #expect(DefaultsViewerTerms(defaults: defaults).hasAccepted(accountID: "a", version: "1"))
        let memory = MemoryViewerTerms()
        memory.accept(accountID: "a", version: ViewerTerms.currentVersion)
        #expect(memory.hasAccepted(accountID: "a", version: ViewerTerms.currentVersion))
    }

    // MARK: Fixtures

    @Test func fixtureChatKeepsTheGapAndTheRules() async throws {
        let chat = FixtureLiveChatService(viewer: .fixtureViewer, slowMode: 30)
        let sent = try await chat.send("Salam", streamID: "s1")
        #expect(sent.userID == "fixture-viewer")
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.liveChatSlowMode, retryAfter: 30))) {
            try await chat.send("Again", streamID: "s1")
        }
        let open = FixtureLiveChatService(viewer: .fixtureViewer)
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.liveChatLink))) {
            try await open.send("see https://x.example", streamID: "s1")
        }
    }

    @Test func fixtureCommentsKeepWhatTheViewerWrites() async throws {
        let registry = FixtureCommentsRegistry()
        let first = registry.service(for: "fixture-1")
        let mine = try await first.post("Mine", replyTo: nil)
        let again = await registry.service(for: "fixture-1").comments(sort: .newest, cursor: nil)
        #expect(again.comments.contains { $0.id == mine.id })
        let held = try await registry.service(for: "fixture-4").post("Held", replyTo: nil)
        #expect(held.isHeld)
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.commentsDisabled))) {
            try await registry.service(for: "fixture-5").post("Off", replyTo: nil)
        }
        await #expect(throws: CoreError.forbidden) { try await first.delete("c-2") }
    }

    @Test func fixturePollCountsOneVote() async throws {
        let community = FixtureCommunityService()
        let post = try #require(await community.posts(channelID: "ch", page: 1).items.first { $0.poll != nil })
        let poll = try await community.vote(["o2"], post: post)
        #expect(poll.totalVotes == 71)
        #expect(poll.options.first { $0.id == "o2" }?.votes == 29)
        await #expect(throws: CoreError.conflict("already_voted")) { try await community.vote(["o1"], post: post) }
        let reread = try #require(await community.posts(channelID: "ch", page: 1).items.first { $0.id == post.id })
        #expect(reread.viewerPollVote == ["o2"])
    }
}
