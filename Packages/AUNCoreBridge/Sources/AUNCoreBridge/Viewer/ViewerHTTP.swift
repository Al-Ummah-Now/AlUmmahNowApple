import Foundation

/// The videos API as the signed-in viewer: the bearer token of `AuthSessionProviding`, JSON in and out, and every refusal
/// kept with its `code` (and `retryAfter`) so screens can say why (`live_chat_slow_mode`, `comments_disabled`,
/// `watch_later_full`…). Writes without a session throw `signInRequired` before anything is sent.
struct ViewerHTTP: Sendable {
    let baseURL: URL
    let auth: any AuthSessionProviding
    let session: URLSession

    init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.auth = auth
        self.session = session
    }

    /// The token, or nil for a guest.
    func token() async throws -> String? { try await credentials().token }

    /// The signed-in viewer's token and the channel they act as, or neither when signed out.
    func credentials() async throws -> ViewerCredentials {
        do {
            let credentials = try await auth.viewerCredentials()
            guard let token = credentials.token, !token.isEmpty else {
                return ViewerCredentials(token: nil, channelID: nil)
            }
            return credentials
        } catch CoreError.signInRequired {
            return ViewerCredentials(token: nil, channelID: nil)
        } catch {
            throw Self.transportError(error)
        }
    }

    private static func transportError(_ error: any Error) -> any Error {
        if error is CancellationError { return CoreError.cancelled }
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CoreError.cancelled
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost:
            return CoreError.offline
        default: return error
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], signedIn: Bool = false) async throws -> T {
        try decode(try await send("GET", path, query: query, requireSession: signedIn))
    }

    func send<T: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws -> T {
        try decode(try await send(method, path, body: body, requireSession: true))
    }

    /// A write whose answer carries nothing the app needs.
    func perform(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws {
        _ = try await send(method, path, body: body, requireSession: true)
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(ViewerDates.decode)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            AUNLog.network.error("Viewer API answer did not decode: \(String(describing: error), privacy: .public)")
            UnreadableAnswers.note(T.self, error)
            throw CoreError.decoding
        }
    }

    func send(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil,
        requireSession: Bool
    ) async throws -> Data {
        let credentials = try await credentials()
        let bearer = credentials.token
        if requireSession, bearer == nil { throw CoreError.signInRequired }
        guard let url = SafeInput.resolveSameOrigin(base: baseURL, path: path, query: query) else {
            throw CoreError.notFound
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setAUNClient()
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if bearer != nil, let channel = credentials.channelID {
            guard SafeInput.isSafeHeaderValue(channel) else { throw CoreError.invalid("channelId") }
            request.setValue(channel, forHTTPHeaderField: "channelId")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.transportError(error)
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Self.error(status: status, data: data, retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
        }
        return data
    }

    /// The error of a refused request. A body with a `code` (or an `error` code) becomes a `Refusal`; `feature_off` hides
    /// the entry point; 401 asks for a sign-in.
    static func error(status: Int, data: Data, retryAfter header: String? = nil) -> CoreError {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = [object?["code"], object?["error"]].compactMap { $0 as? String }
            .first { !$0.isEmpty && $0.range(of: #"^[a-z][a-z0-9_]*$"#, options: .regularExpression) != nil }
        if code == Refusal.featureOff { return .featureOff }
        if status == 401 { return .signInRequired }
        // A 409 whose code the apps have no text for is a plain conflict (a duplicate report, a video already saved).
        if status == 409, let code, !Refusal.viewerCodes.contains(code) { return .conflict(code) }
        let retry = (object?["retryAfter"] as? NSNumber)?.intValue ?? header.flatMap { Int($0) }
        if let code {
            let message = (object?["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .refused(Refusal(code: code, message: message?.isEmpty == false ? message : nil, retryAfter: retry))
        }
        switch status {
        case 403: return .forbidden
        case 404: return .notFound
        case 409: return .conflict("conflict")
        case 429: return .refused(Refusal(code: Refusal.rateLimited, retryAfter: retry))
        default: return .http(status: status)
        }
    }
}

/// The API's dates: ISO 8601 with or without fractions, or milliseconds since 1970.
enum ViewerDates {
    static func decode(_ decoder: any Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        if let millis = try? container.decode(Double.self) { return Date(timeIntervalSince1970: millis / 1000) }
        let text = try container.decode(String.self)
        if let date = parse(text) { return date }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a date")
    }

    static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }
}

/// `{ "result": … }`, `{ "data": … }` or the value itself: the API wraps some answers and not others.
struct Wrapped<T: Decodable>: Decodable {
    let value: T

    private enum Keys: String, CodingKey { case result, data }

    init(from decoder: any Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: Keys.self) {
            for key in [Keys.result, .data] where keyed.contains(key) {
                do {
                    value = try keyed.decode(T.self, forKey: key)
                    return
                } catch {
                    UnreadableAnswers.note(T.self, error)
                    throw CoreError.decoding
                }
            }
        }
        value = try T(from: decoder)
    }
}

/// An answer the app reads nothing from.
struct Ignored: Decodable {}

/// Text the person wrote, checked before it is sent: trimmed, and not empty or over the limit.
public enum ViewerText {
    /// Video and post comments (`lib/comments.ts`).
    public static let commentLimit = 10_000
    /// Live chat messages, in code points (`live-apps.ts`).
    public static let chatLimit = 500
    /// A report's details (`moderation/reports`).
    public static let reportLimit = 5_000
    /// A playlist's title.
    public static let playlistTitleLimit = 150

    public static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Code points, as the server counts them.
    public static func length(_ text: String) -> Int { text.unicodeScalars.count }
}
