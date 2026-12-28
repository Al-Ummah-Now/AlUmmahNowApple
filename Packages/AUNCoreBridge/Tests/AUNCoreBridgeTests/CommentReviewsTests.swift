import Foundation
import Testing

@testable import AUNCoreBridge

/// The live connection that tells a viewer what the channel decided, with the messages the server sends.
struct CommentReviewsTests {
    private struct SignedIn: AuthSessionProviding {
        var token: String? = "tok_viewer"
        func accessToken() async throws -> String? { token }
    }

    /// Plays the server's messages in order, then loses the connection.
    private actor Script: TextSocket {
        private var answers: [String]
        private(set) var sent: [String] = []
        init(_ answers: [String]) { self.answers = answers }
        func send(_ text: String) { sent.append(text) }
        func receive() throws -> String {
            if answers.isEmpty { throw URLError(.networkConnectionLost) }
            return answers.removeFirst()
        }
        nonisolated func close() {}
    }

    private final class Sockets: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [Script]
        private var openings = 0
        init(_ scripts: [Script]) { waiting = scripts }
        var opened: Int { lock.withLock { openings } }
        func next() -> Script {
            lock.withLock {
                openings += 1
                return waiting.isEmpty ? Script([]) : waiting.removeFirst()
            }
        }
    }

    private static let hello = #"{"type":"connection_acknowledged","sessionId":"s1"}"#
    private static let signedIn = #"{"type":"authenticated","userId":"user-1","sessionId":"s1"}"#
    private static let subscribed = #"{"type":"subscribed","channel":"user:user-1"}"#

    private static func reviewed(_ id: String, _ text: String) -> String {
        """
        {"type":"comment_reviewed","channel":"user:user-1","timestamp":1,"data":{"type":"comment_reviewed","kind":"video",
        "targetId":"v1","commentId":"\(id)","parentCommentId":null,"comment":{"id":"\(id)","text":"\(text)","isEdited":true}}}
        """
    }

    private func fields(_ text: String) throws -> [String: String] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String])
    }

    @Test func signsInListensToTheViewersOwnChannelAndReadsDecisions() async throws {
        let script = Script([
            Self.hello, Self.signedIn, Self.subscribed, #"{"type":"new_notification","data":{"type":"new_notification"}}"#,
            Self.reviewed("c1", "New & <b>"),
        ])
        let sockets = Sockets([script])
        let reviews = NativeCommentReviews(auth: SignedIn(), wait: { _ in throw CancellationError() }) { sockets.next() }
        var events: [CommentReviewEvent] = []
        for await event in reviews.events() { events.append(event) }
        #expect(events == [.reviewed(CommentReview(commentID: "c1", text: "New & <b>", isEdited: true))])
        let sent = await script.sent
        #expect(try fields(sent[0]) == ["type": "authenticate", "token": "tok_viewer"])
        #expect(try fields(sent[1]) == ["type": "subscribe", "channel": "user:user-1"])
        #expect(sent.count == 2)
    }

    @Test func aLostConnectionOpensAgainAndSaysSo() async {
        let expired = #"{"type":"error","error":"Token expired; authenticate again","code":"AUTH_EXPIRED"}"#
        let sockets = Sockets([
            Script([Self.hello, Self.signedIn, expired, Self.reviewed("no", "never read")]),
            Script([Self.hello, Self.signedIn, Self.reviewed("c2", "Kept")]),
        ])
        let reviews = NativeCommentReviews(auth: SignedIn(), wait: { _ in }) { sockets.next() }
        var events: [CommentReviewEvent] = []
        for await event in reviews.events() {
            events.append(event)
            if events.count == 2 { break }
        }
        #expect(events == [.reconnected, .reviewed(CommentReview(commentID: "c2", text: "Kept", isEdited: true))])
    }

    @Test func aGuestOpensNoConnection() async {
        let sockets = Sockets([])
        for await _ in NativeCommentReviews(auth: SignedIn(token: nil), open: { sockets.next() }).events() {
            Issue.record("a guest heard a decision")
        }
        #expect(sockets.opened < 1)
    }

    @Test func theAddressIsTheBrandsOwn() {
        #expect(AppEnvironment.qa.realtimeURL.absoluteString == "wss://\(AppBrand.current.environments.qa.hosts.realtime)/ws")
    }
}
