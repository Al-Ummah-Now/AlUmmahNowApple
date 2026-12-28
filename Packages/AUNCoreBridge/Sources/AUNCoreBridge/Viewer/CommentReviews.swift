import Foundation

/// The channel decided on a text of the viewer's own comment that waited: everyone reads `text` from now on.
public struct CommentReview: Hashable, Sendable {
    public var commentID: String
    public var text: String
    public var isEdited: Bool

    public init(commentID: String, text: String, isEdited: Bool) {
        self.commentID = commentID
        self.text = text
        self.isEdited = isEdited
    }
}

public enum CommentReviewEvent: Hashable, Sendable {
    case reviewed(CommentReview)
    /// The connection was lost and is back: a decision made in between was missed.
    case reconnected
}

/// The decisions on the signed-in viewer's own comments, for as long as the stream is read.
public protocol CommentReviewWatching: Sendable {
    func events() -> AsyncStream<CommentReviewEvent>
}

/// No live connection: fixtures and guests.
public struct NoCommentReviews: CommentReviewWatching {
    public init() {}
    public func events() -> AsyncStream<CommentReviewEvent> { AsyncStream { $0.finish() } }
}

/// One live connection, in text messages.
protocol TextSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close()
}

private struct URLSessionTextSocket: TextSocket {
    let task: URLSessionWebSocketTask

    func send(_ text: String) async throws { try await task.send(.string(text)) }
    func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): text
        case .data(let data): String(bytes: data, encoding: .utf8) ?? ""
        @unknown default: ""
        }
    }
    func close() { task.cancel(with: .goingAway, reason: nil) }
}

/// `comment_reviewed` on the viewer's own channel of the site's live connection. The connection opens with the first read
/// and closes when reading stops; a lost one is opened again with a fresh token, later each time.
public struct NativeCommentReviews: CommentReviewWatching {
    private let auth: any AuthSessionProviding
    private let open: @Sendable () -> any TextSocket
    private let wait: @Sendable (Duration) async throws -> Void

    public init(url: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        self.init(auth: auth) {
            let task = session.webSocketTask(with: url)
            task.resume()
            return URLSessionTextSocket(task: task)
        }
    }

    init(
        auth: any AuthSessionProviding,
        wait: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        open: @escaping @Sendable () -> any TextSocket
    ) {
        self.auth = auth
        self.wait = wait
        self.open = open
    }

    public func events() -> AsyncStream<CommentReviewEvent> {
        AsyncStream { continuation in
            let task = Task {
                await run { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct Answer: Decodable {
        struct Review: Decodable {
            struct Comment: Decodable {
                var text: String
                var isEdited: Bool?
            }
            var type: String?
            var commentId: String?
            var comment: Comment?
        }
        var type: String
        var userId: String?
        var code: String?
        var data: Review?
    }

    private func run(_ yield: @escaping @Sendable (CommentReviewEvent) -> Void) async {
        var failures = 0
        var wasOpen = false
        while !Task.isCancelled {
            // Signed out, or the session ended: nothing to watch.
            guard let token = try? await auth.accessToken(), !token.isEmpty else { return }
            let socket = open()
            let signedIn = await withTaskCancellationHandler {
                await serve(socket, token: token, isAgain: wasOpen, yield)
            } onCancel: {
                socket.close()
            }
            socket.close()
            failures = signedIn ? 1 : failures + 1
            wasOpen = wasOpen || signedIn
            guard (try? await wait(.seconds(min(60, 1 << min(failures, 6))))) != nil else { return }
        }
    }

    /// Reads one connection until it ends. Whether it was signed in.
    private func serve(
        _ socket: any TextSocket, token: String, isAgain: Bool, _ yield: @Sendable (CommentReviewEvent) -> Void
    ) async -> Bool {
        // Keeps the connection open, and hears from the server once the token has expired.
        let ping = Task {
            while (try? await Task.sleep(for: .seconds(30))) != nil {
                do { try await socket.send(#"{"type":"ping"}"#) } catch { return socket.close() }
            }
        }
        defer { ping.cancel() }
        var signedIn = false
        do {
            try await socket.send(Self.message(["type": "authenticate", "token": token]))
            while true {
                let text = try await socket.receive()
                guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(text.utf8)) else { continue }
                if answer.type == "error", answer.code?.hasPrefix("AUTH") == true { return signedIn }
                if answer.type == "authenticated", let user = answer.userId {
                    try await socket.send(Self.message(["type": "subscribe", "channel": "user:\(user)"]))
                    signedIn = true
                    if isAgain { yield(.reconnected) }
                } else if let review = Self.review(answer) {
                    yield(.reviewed(review))
                }
            }
        } catch {
            return signedIn
        }
    }

    private static func review(_ answer: Answer) -> CommentReview? {
        guard let data = answer.data, data.type == "comment_reviewed", let id = data.commentId, let comment = data.comment
        else { return nil }
        return CommentReview(commentID: id, text: comment.text, isEdited: comment.isEdited ?? false)
    }

    private static func message(_ fields: [String: String]) throws -> String {
        String(bytes: try JSONEncoder().encode(fields), encoding: .utf8) ?? ""
    }
}
