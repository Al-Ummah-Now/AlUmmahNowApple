import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

/// A comment the server refuses because it came too soon after others.
@MainActor
struct SendPauseTests {
    /// Comments whose server says "too often" until `refuses` is off, and counts what it was asked.
    private actor TooOften: CommentsServicing {
        private(set) var asked = 0
        private let retryAfter: Int?
        private var refuses = true
        private let comments = FixtureCommentsService(parentID: "v")

        init(retryAfter: Int?) { self.retryAfter = retryAfter }
        func relent() { refuses = false }
        func comments(sort: CommentSort, cursor: String?) async throws -> CommentsPage {
            await comments.comments(sort: sort, cursor: cursor)
        }
        func replies(to commentID: String, cursor: String?) async throws -> ViewerPage<ViewerComment> {
            await comments.replies(to: commentID, cursor: cursor)
        }
        func post(_ text: String, replyTo commentID: String?) async throws -> ViewerComment {
            asked += 1
            if refuses { throw CoreError.refused(Refusal(code: Refusal.rateLimited, retryAfter: retryAfter)) }
            return try await comments.post(text, replyTo: commentID)
        }
        func edit(_ commentID: String, text: String) async throws -> SavedCommentEdit {
            try await comments.edit(commentID, text: text)
        }
        func delete(_ commentID: String) async throws { try await comments.delete(commentID) }
        func setLiked(_ liked: Bool, commentID: String) async throws -> LikeResult {
            try await comments.setLiked(liked, commentID: commentID)
        }
    }

    /// The server is not asked again before the time it named, at most a minute; then the same text goes out.
    @Test(arguments: [(12, 12), (3_600, 60)])
    func aCommentSentTooOftenWaitsAndGoesOutLater(named: Int, waits: Int) async {
        var time = ContinuousClock.now
        let actions = Self.actions()
        let service = TooOften(retryAfter: named)
        let model = CommentsModel(service: service, actions: actions, pause: SendPause { time })
        await model.load()
        #expect(!(await model.post("Salam")))
        #expect(model.tooOften == .comment)
        #expect(actions.notice == nil, "said in the form, not once more on every page behind it")
        await service.relent()
        time = time.advanced(by: .seconds(waits - 1))
        #expect(!(await model.post("Salam", replyTo: model.comments.first)))
        #expect(model.tooOften == .reply, "said in the form that was used")
        #expect(await service.asked == 1)
        time = time.advanced(by: .seconds(1))
        #expect(await model.post("Salam"))
        #expect(model.tooOften == nil, "nothing to wait for any more")
        #expect(await service.asked == 2)
    }

    @Test func withoutATimeTheNextTryIsAsked() async {
        let service = TooOften(retryAfter: nil)
        let model = CommentsModel(service: service, actions: Self.actions())
        #expect(!(await model.post("Salam")))
        await service.relent()
        #expect(await model.post("Salam"))
    }

    private static func actions() -> ViewerActions {
        let store = FixtureViewerService()
        let registry = FixtureCommentsRegistry()
        return ViewerActions(
            engagement: store, library: store, videoComments: { registry.service(for: $0) },
            community: FixtureCommunityService(), commentReviews: NoCommentReviews(),
            liveChat: FixtureLiveChatService(viewer: .fixtureViewer), terms: MemoryViewerTerms(), isSignedIn: { true },
            currentUserID: { "fixture-viewer" }, signIn: {})
    }
}
