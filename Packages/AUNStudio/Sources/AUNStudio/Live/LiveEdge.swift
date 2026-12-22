import AUNCoreBridge
import Foundation

/// A request that got no answer. Holds the URL loading system's code only: its error carries the address, and with it
/// the stream key.
public struct LiveNoAnswer: Error, Equatable, Sendable {
    public var code: Int
    public init(code: Int) { self.code = code }
}

/// Sends one file to the live edge.
public protocol LiveEdgeSending: Sendable {
    /// The status and the body of the answer. Throws `LiveNoAnswer`, or `CancellationError`.
    func put(_ data: Data, to url: URL, contentType: String) async throws -> (status: Int, body: Data)
}

public final class LiveEdgeClient: NSObject, LiveEdgeSending, URLSessionTaskDelegate {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        // No byte moved for this long: the connection is gone.
        configuration.timeoutIntervalForRequest = 10
        // A segment that needs longer than the queue holds is no use any more.
        configuration.timeoutIntervalForResource = LiveSegmentQueue.limit
        session = URLSession(configuration: configuration)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func put(_ data: Data, to url: URL, contentType: String) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        do {
            let (body, response) = try await session.upload(for: request, from: data, delegate: self)
            guard let http = response as? HTTPURLResponse else { throw LiveNoAnswer(code: 0) }
            return (http.statusCode, body)
        } catch let error as LiveNoAnswer {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw LiveNoAnswer(code: (error as NSError).code)
        }
    }

    /// The address holds the stream key, so it is never repeated to wherever a redirect points.
    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// A failed request to the live edge, for the log and error reports. The stream key is taken out of every part.
public struct LiveRequestFailure: Equatable, Sendable {
    public var request: String
    /// nil when there was no answer.
    public var status: Int?
    public var response: String

    init(url: URL, status: Int?, response: String, key: LiveStreamKey) {
        request = key.removed(from: "PUT \(url.absoluteString)")
        self.status = status
        // The key goes first: a cut through the middle of it would leave a part that no longer matches.
        self.response = String(key.removed(from: response).prefix(500))
    }

    static func log(_ failure: LiveRequestFailure) {
        AUNLog.studio.error(
            """
            Live: \(failure.request, privacy: .public) failed: \(failure.status ?? 0) \
            \(failure.response, privacy: .public)
            """)
    }
}
