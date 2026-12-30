import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

/// Comments, community posts, live chat writing, the guidelines gate and person blocks as the signed-in viewer.
@MainActor
struct ViewerCommunityTests {
    final class Account {
        var signedIn: Bool
        let signsIn: Bool
        var signInCount = 0

        init(signedIn: Bool = true, signsIn: Bool = true) {
            self.signedIn = signedIn
            self.signsIn = signsIn
        }
    }

    /// A chat that refuses every message with `code`, waiting `retryAfter` seconds.
    actor RefusingChat: LiveChatWriting {
        let code: String
        let retryAfter: Int?
        init(_ code: String, retryAfter: Int? = nil) {
            self.code = code
            self.retryAfter = retryAfter
        }
        func viewerState(streamID: String) -> LiveViewerState { LiveViewerState(canPost: true) }
        func send(_ text: String, streamID: String) throws -> LiveChatMessage {
            throw CoreError.refused(Refusal(code: code, retryAfter: retryAfter))
        }
        func moderate(_ action: LiveChatAction, messageID: String, streamID: String) throws {
            throw CoreError.refused(Refusal(code: Refusal.liveChatCannotBlock))
        }
        func held(streamID: String) -> [LiveChatMessage] { [] }
        func setReminder(_ on: Bool, streamID: String) -> LiveViewerState.Reminder { .init() }
    }

    private func actions(
        account: Account = Account(), chat: any LiveChatWriting = FixtureLiveChatService(viewer: .fixtureViewer),
        community: any CommunityServicing = FixtureCommunityService(), terms: any ViewerTermsStoring = MemoryViewerTerms(),
        reviews: any CommentReviewWatching = NoCommentReviews()
    ) -> ViewerActions {
        let store = FixtureViewerService()
        let registry = FixtureCommentsRegistry()
        return ViewerActions(
            engagement: store, library: store, videoComments: { registry.service(for: $0) }, community: community,
            commentReviews: reviews, liveChat: chat, terms: terms, isSignedIn: { account.signedIn },
            currentUserID: { account.signedIn ? "fixture-viewer" : nil },
            signIn: {
                account.signInCount += 1
                if account.signsIn { account.signedIn = true }
            })
    }

    // MARK: Comments

    @Test func commentsLoadPinnedFirstAndSortChangesTheOrder() async {
        let actions = actions()
        let model = CommentsModel(service: actions.videoComments("fixture-1"), actions: actions)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.comments.first?.isPinned == true)
        await model.setSort(.newest)
        #expect(model.sort == .newest)
        #expect(model.comments.map(\.id) == ["c-1", "c-2"])
    }

    @Test func aPostedCommentShowsAfterThePinnedOneAndCounts() async {
        let actions = actions()
        let model = CommentsModel(service: actions.videoComments("fixture-1"), actions: actions)
        await model.load()
        let before = model.count
        #expect(await model.post("  New one  "))
        #expect(model.comments.map(\.text).contains("New one"))
        #expect(model.comments.first?.isPinned == true)
        #expect(model.comments[1].text == "New one")
        #expect(model.count == before + 1)
        #expect(model.comments[1].isWritten(by: actions.currentUserID))
    }

    @Test func aReplyOpensItsThreadAndCounts() async {
        let actions = actions()
        let model = CommentsModel(service: actions.videoComments("fixture-1"), actions: actions)
        await model.load()
        let parent = model.comments.first { $0.id == "c-2" }!
        #expect(await model.post("Yes, soon", replyTo: parent))
        #expect(model.expanded.contains("c-2"))
        #expect(model.replies["c-2"]?.map(\.text) == ["Yes, soon"])
        #expect(model.comments.first { $0.id == "c-2" }?.repliesCount == 1)
    }

    @Test func editDeleteAndLikeChangeTheComment() async {
        let actions = actions()
        let model = CommentsModel(service: actions.videoComments("fixture-1"), actions: actions)
        await model.load()
        _ = await model.post("Mine")
        let mine = model.comments.first { $0.text == "Mine" }!
        #expect(await model.edit(mine, text: "Mine, edited"))
        #expect(model.comments.first { $0.id == mine.id }?.isEdited == true)
        #expect(model.comments.first { $0.id == mine.id }?.text == "Mine, edited")
        let other = model.comments.first { $0.id == "c-2" }!
        await model.toggleLike(other)
        #expect(model.comments.first { $0.id == "c-2" }?.isLiked == true)
        #expect(model.comments.first { $0.id == "c-2" }?.likesCount == other.likesCount + 1)
        await model.delete(mine)
        #expect(!model.comments.contains { $0.id == mine.id })
    }

    @Test func someoneElsesCommentCannotBeDeleted() async {
        let actions = actions()
        let model = CommentsModel(service: actions.videoComments("fixture-1"), actions: actions)
        await model.load()
        await model.delete(model.comments.first { $0.id == "c-2" }!)
        #expect(model.comments.contains { $0.id == "c-2" })
        #expect(actions.notice == "viewer.refusal.failed")
    }

    @Test func aHeldCommentSaysSoAndOffClosesWriting() async {
        let actions = actions()
        let held = CommentsModel(service: actions.videoComments("fixture-4"), actions: actions)
        await held.load()
        #expect(held.setting == .held)
        #expect(await held.post("Wait for it"))
        #expect(held.heldNotice)
        let off = CommentsModel(service: actions.videoComments("fixture-5"), actions: actions)
        await off.load()
        #expect(off.isOff)
        #expect(!(await off.post("Hi")))
        #expect(actions.notice == "viewer.comments.off")
    }

    private struct Reviews: CommentReviewWatching {
        let sent: [CommentReviewEvent]
        func events() -> AsyncStream<CommentReviewEvent> {
            AsyncStream { continuation in
                for event in sent { continuation.yield(event) }
                continuation.finish()
            }
        }
    }

    @Test func aNewTextWaitsUntilTheChannelDecides() async throws {
        let review = CommentReview(commentID: "c-own", text: "Changed", isEdited: true)
        let actions = actions(reviews: Reviews(sent: [.reviewed(review)]))
        let model = CommentsModel(service: actions.videoComments("fixture-4"), actions: actions)
        await model.load()
        #expect(!model.isWaiting)
        let mine = try #require(model.comments.first { $0.id == "c-own" })
        #expect(await model.edit(mine, text: " Changed "))
        var shown = try #require(model.comments.first { $0.id == "c-own" })
        #expect(shown.text == "Changed" && shown.isEditHeld && !shown.isHeld)
        #expect(model.isWaiting)
        await model.followReviews()
        shown = try #require(model.comments.first { $0.id == "c-own" })
        #expect(shown.text == "Changed" && shown.isEdited && !shown.isEditHeld)
        #expect(!model.isWaiting)
    }

    @Test func theKeptTextComesBackAndAHeldCommentIsShown() async throws {
        let kept = CommentReview(commentID: "c-own", text: "Barakallahu feekum.", isEdited: false)
        let approved = CommentReview(commentID: "mine-1", text: "Wait for it", isEdited: false)
        let actions = actions(reviews: Reviews(sent: [.reviewed(kept), .reviewed(approved)]))
        let model = CommentsModel(service: actions.videoComments("fixture-4"), actions: actions)
        await model.load()
        #expect(await model.edit(try #require(model.comments.first { $0.id == "c-own" }), text: "Changed"))
        #expect(await model.post("Wait for it"))
        #expect(model.heldNotice && model.isWaiting)
        await model.followReviews()
        #expect(model.comments.first { $0.id == "c-own" }?.text == "Barakallahu feekum.")
        #expect(model.comments.allSatisfy { !$0.isHeld && !$0.isEditHeld })
        #expect(!model.heldNotice && !model.isWaiting)
    }

    @Test func aGuestsLikeAsksForASignInFirst() async {
        let account = Account(signedIn: false, signsIn: false)
        let actions = actions(account: account)
        let model = CommentsModel(service: actions.videoComments("fixture-1"), actions: actions)
        await model.load()
        let comment = model.comments[0]
        await model.toggleLike(comment)
        #expect(account.signInCount == 1)
        #expect(model.comments[0].isLiked == comment.isLiked)
    }

    // MARK: Guidelines

    @Test func theGuidelinesAreAskedOncePerAccount() async {
        let terms = MemoryViewerTerms()
        let actions = actions(terms: terms)
        #expect(!actions.hasAcceptedTerms)
        let gate = TermsGate()
        var allowed: Bool?
        let asking = Task { allowed = await gate.allow(actions) }
        // `allow` asks only after the sign-in check, its own suspension: one yield was not always enough.
        for _ in 0..<100 where !gate.isAsking { await Task.yield() }
        #expect(gate.isAsking)
        gate.answer(true, actions: actions)
        #expect(!gate.isAsking)
        // The reply editor opened while this sheet was still closing froze the app: the answer waits until it is gone.
        for _ in 0..<100 { await Task.yield() }
        #expect(allowed == nil)
        gate.dismissed()
        await asking.value
        #expect(allowed == true)
        #expect(actions.hasAcceptedTerms)
        #expect(terms.hasAccepted(accountID: "fixture-viewer", version: ViewerTerms.currentVersion))
        #expect(await gate.allow(actions))
        #expect(!gate.isAsking)
    }

    @Test func cancellingTheGuidelinesWritesNothing() async {
        let actions = actions()
        let gate = TermsGate()
        async let allowed = gate.allow(actions)
        for _ in 0..<100 where !gate.isAsking { await Task.yield() }
        gate.dismissed()
        #expect(!(await allowed))
        #expect(!actions.hasAcceptedTerms)
    }

    @Test func aGuestWhoCancelsTheSignInIsNotAskedForTheGuidelines() async {
        let account = Account(signedIn: false, signsIn: false)
        let gate = TermsGate()
        #expect(!(await gate.allow(actions(account: account))))
        #expect(!gate.isAsking)
        #expect(account.signInCount == 1)
    }

    // MARK: Blocks

    @Test func aBlockedPersonIsHiddenInCommentsAndChat() {
        let store = ViewerBlockStore(defaults: UserDefaults(suiteName: "blocks-\(UUID().uuidString)")!)
        let comments = FixtureCommentsService.sample(parentID: "v")
        store.blockPerson(id: "u-khalid", name: "Khalid Mansour")
        #expect(store.filterComments(comments).allSatisfy { $0.author.userID != "u-khalid" })
        #expect(store.isChatUserBlocked(id: "u-khalid"))
        #expect(store.entries.first?.kind == .person)
        store.blockChatUser(id: "u-khalid", name: "Khalid")
        #expect(store.entries.count == 1)
        store.unblock(id: store.entries[0].id)
        #expect(store.filterComments(comments).count == comments.count)
    }

    @Test func blocksReachTheSyncHook() async {
        actor Seen: ViewerBlockSyncing {
            var blocked: [String] = []
            var unblocked: [String] = []
            func blocked(_ entry: BlockedEntry) { blocked.append(entry.id) }
            func unblocked(id: String) { unblocked.append(id) }
        }
        let seen = Seen()
        let store = ViewerBlockStore(defaults: UserDefaults(suiteName: "blocks-\(UUID().uuidString)")!)
        store.sync = seen
        store.blockPerson(id: "u1", name: "One")
        store.unblock(id: "user:id:u1")
        for _ in 0..<20 where await seen.unblocked.isEmpty { await Task.yield() }
        #expect(await seen.blocked == ["user:id:u1"])
        #expect(await seen.unblocked == ["user:id:u1"])
    }

    // MARK: Community

    @Test func aPostLikeAndAPollVoteShowAtOnce() async {
        let actions = actions()
        let model = ChannelPageModel(channelID: "ch", actions: actions, tab: .posts)
        await model.load()
        let poll = model.posts.first { $0.poll != nil }!
        await model.vote(poll, options: ["o1"])
        let voted = model.posts.first { $0.id == poll.id }!
        #expect(voted.viewerPollVote == ["o1"])
        #expect(voted.poll?.totalVotes == (poll.poll?.totalVotes ?? 0) + 1)
        await model.vote(voted, options: ["o2"])
        #expect(model.posts.first { $0.id == poll.id }?.viewerPollVote == ["o1"])
        let post = model.posts[1]
        await model.toggleLike(post)
        #expect(model.posts[1].viewerHasLiked)
        #expect(model.posts[1].likes == post.likes + 1)
        await model.toggleLike(model.posts[1])
        #expect(model.posts[1].likes == post.likes)
    }

    @Test func theChannelPageReadsItsVideos() async {
        let model = ChannelPageModel(channelID: "ch", actions: actions())
        await model.load()
        #expect(model.videosPhase == .loaded)
        #expect(!model.videos.isEmpty)
    }

    // MARK: Live chat

    @Test func aSentMessageShowsAtOnceAndStartsTheGap() async {
        let actions = actions(chat: FixtureLiveChatService(viewer: .fixtureViewer, slowMode: 10))
        var clock = Date(timeIntervalSince1970: 1_000)
        let writer = LiveChatWriter(streamID: "s", channelID: nil, actions: actions) { clock }
        await writer.load()
        #expect(writer.slowModeSeconds == 10)
        writer.draft = "Salam"
        #expect(writer.canSend)
        #expect(await writer.send())
        #expect(writer.draft.isEmpty)
        #expect(writer.merged([]).map(\.text) == ["Salam"])
        #expect(writer.secondsLeft() == 10)
        writer.draft = "Again"
        #expect(!writer.canSend)
        #expect(!(await writer.send()))
        #expect(writer.notice == "viewer.chat.refusal.slowMode")
        clock = clock.addingTimeInterval(4)
        #expect(writer.secondsLeft() == 6)
    }

    @Test func theServersWaitStartsTheCountdown() async {
        let actions = actions(chat: RefusingChat(Refusal.liveChatSlowMode, retryAfter: 25))
        let clock = Date(timeIntervalSince1970: 1_000)
        let writer = LiveChatWriter(streamID: "s", channelID: nil, actions: actions) { clock }
        await writer.load()
        writer.draft = "Hi"
        #expect(!(await writer.send()))
        #expect(writer.secondsLeft() == 25)
        #expect(writer.notice == "viewer.chat.refusal.slowMode")
        #expect(writer.draft == "Hi")
    }

    @Test func eachChatRuleSaysWhy() async {
        for (code, key) in [
            (Refusal.liveChatLink, "viewer.chat.refusal.link"),
            (Refusal.liveChatBlockedWord, "viewer.chat.refusal.blockedWord"),
            (Refusal.liveChatDuplicate, "viewer.chat.refusal.duplicate"),
            (Refusal.liveChatTooLong, "viewer.refusal.tooLong"),
        ] {
            let writer = LiveChatWriter(streamID: "s", channelID: nil, actions: actions(chat: RefusingChat(code)))
            await writer.load()
            writer.draft = "Hi"
            await writer.send()
            #expect(writer.notice == key)
        }
        let actions = actions(chat: RefusingChat(Refusal.banned))
        let banned = LiveChatWriter(streamID: "s", channelID: nil, actions: actions)
        await banned.load()
        banned.draft = "Hi"
        await banned.send()
        #expect(actions.notice == "viewer.refusal.banned")
    }

    @Test func aSubscribersOnlyChatAsksToSubscribe() async {
        let actions = actions(chat: FixtureLiveChatService(viewer: .fixtureViewer, subscribersOnly: true))
        let writer = LiveChatWriter(streamID: "s", channelID: "fixture-channel", actions: actions)
        await writer.load()
        #expect(writer.needsSubscription)
        writer.draft = "Hi"
        #expect(!writer.canSend)
        await writer.subscribe()
        #expect(!writer.needsSubscription)
        #expect(writer.canSend)
    }

    @Test func removingOwnMessageAndModeratorActions() async {
        let chat = FixtureLiveChatService(viewer: .fixtureViewer, moderator: true)
        let actions = actions(chat: chat)
        let writer = LiveChatWriter(streamID: "s", channelID: nil, actions: actions)
        await writer.load()
        #expect(writer.canModerate)
        writer.draft = "Mine"
        await writer.send()
        let mine = writer.merged([])[0]
        #expect(writer.isMine(mine))
        let other = LiveChatMessage(id: "o1", userID: "u2", authorName: "Other", text: "Hi", offsetMs: 0)
        await writer.moderate(.pin, other)
        #expect(writer.pinned(nil)?.id == "o1")
        await writer.moderate(.unpin, other)
        #expect(writer.pinned(other) == nil)
        writer.pinnedChanged()
        #expect(writer.pinned(other)?.id == "o1")
        await writer.moderate(.blockAuthor, other)
        #expect(writer.merged([other]).map(\.id) == [mine.id])
        await writer.moderate(.blockAuthor, mine)
        #expect(actions.notice == "viewer.chat.refusal.cannotBlock")
        await writer.moderate(.remove, mine)
        #expect(writer.merged([]).isEmpty)
        let log = await chat.actions.map(\.0)
        #expect(log == [.pin, .unpin, .blockAuthor, .remove])
    }

    @Test func aViewerOnlyRemovesTheirOwnMessages() async {
        let writer = LiveChatWriter(streamID: "s", channelID: nil, actions: actions())
        await writer.load()
        let other = LiveChatMessage(id: "o1", userID: "u2", authorName: "Other", text: "Hi", offsetMs: 0)
        await writer.moderate(.remove, other)
        #expect(writer.merged([other]).count == 1)
    }

    @Test func theReminderTogglesWithItsCount() async {
        let writer = LiveChatWriter(streamID: FixtureLiveService.comingID, channelID: nil, actions: actions())
        await writer.load()
        #expect(writer.reminder?.enabled == true)
        let count = writer.reminder?.count ?? 0
        await writer.toggleReminder()
        #expect(writer.reminder?.isSet == true)
        #expect(writer.reminder?.count == count + 1)
        await writer.toggleReminder()
        #expect(writer.reminder?.isSet == false)
    }

    @Test func refusalsHaveTheirOwnText() {
        #expect(ViewerActions.notice(for: CoreError.refused(Refusal(code: Refusal.commentsDisabled))) == "viewer.comments.off")
        #expect(
            ViewerActions.notice(for: CoreError.refused(Refusal(code: Refusal.liveChatSubscribersOnly)))
                == "viewer.chat.subscribersOnly")
        #expect(ViewerActions.notice(for: CoreError.conflict("already_voted")) == "viewer.post.alreadyVoted")
        #expect(ViewerActions.notice(for: CoreError.refused(Refusal(code: "too_long"))) == "viewer.refusal.tooLong")
    }
}
