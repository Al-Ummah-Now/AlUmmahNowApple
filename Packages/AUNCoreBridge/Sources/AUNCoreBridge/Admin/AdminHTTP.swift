import Foundation

/// Calls to the staff services with the signed-in person's bearer token, over the private session. URLs and bodies are
/// never logged: they name reviews, people and what was reported.
struct AdminHTTP: Sendable {
    let accounts: any AccountServicing
    let session: URLSession
    /// Throws the server's own reasons (``AdminRefusal``); the review queue has its own errors for them.
    var namesRefusals = false

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            if let date = date(try decoder.singleValueContainer().decode(String.self)) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not ISO 8601"))
        }
        return decoder
    }()

    /// ISO 8601 with or without fractions, or SQLite's own `2026-12-24 10:00:00`, which is UTC.
    static func date(_ text: String) -> Date? {
        let whole = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? whole.date(from: text)
            ?? whole.date(from: text.replacingOccurrences(of: " ", with: "T") + "Z")
    }

    private struct Envelope<T: Decodable>: Decodable { let result: T }

    private struct ErrorBody: Decodable {
        let code: String?
        let error: String?
        let decision: String?
        let decidedByName: String?
        let decidedAt: Date?
        let assignedToName: String?
    }

    func send(
        _ method: String, _ base: URL, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        try await answer(method, base, path, query: query, body: body, headers: headers).data
    }

    func answer(
        _ method: String, _ base: URL, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil,
        headers: [String: String] = [:]
    ) async throws -> (data: Data, http: HTTPURLResponse) {
        guard let url = SafeInput.resolveSameOrigin(base: base, path: path, query: query) else {
            throw SafeInput.isSafeNetworkURL(base) ? CoreError.notFound : CoreError.forbidden
        }
        var request = PrivateMediaSession.request(url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setAUNClient()
        guard let token = try await accounts.accessToken() else { throw CoreError.signInRequired }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) {
            throw CoreError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw CoreError.http(status: 0) }
        guard (200..<300).contains(http.statusCode) else { throw failure(status: http.statusCode, data: data) }
        return (data, http)
    }

    private struct VideoAddress: Decodable {
        struct Copy: Decodable { let src: String }

        /// Every ready copy, in the order to try them; servers from before it only have `playUrl`.
        let sources: [Copy]?
        let playUrl: String?
        let videoUrl: String?
    }

    /// Where staff watch a video, as on the web admin: signed for a short while, so it is asked for when it is wanted and
    /// kept nowhere. The copies in the order to try them; none when the video has nothing to play yet.
    func videoAddresses(_ base: URL, _ id: String) async throws -> [URL] {
        let found = try Self.decode(
            VideoAddress.self, try await send("GET", base, "/api/content/videos/\(try NativeAdminDecisions.step(id))"))
        let copies: [String?] = (found.sources ?? []).map(\.src)
        let addresses = (copies.isEmpty ? [found.playUrl] : copies) + [found.videoUrl]
        return addresses.compactMap(Self.playable).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func playable(_ address: String?) -> URL? {
        address.flatMap(URL.init(string:)).flatMap { SafeInput.isSafeNetworkURL($0) ? $0 : nil }
    }

    func failure(status: Int, data: Data) -> any Error {
        let body = try? Self.decoder.decode(ErrorBody.self, from: data)
        // Older routes put the code where the words go.
        let code = body?.code ?? body?.error ?? ""
        switch (status, body?.code) {
        // A 401 too, but the account is still signed in: only the sign-in is too old for this action.
        case (_, "step_up_required"): return ReviewError.stepUpRequired
        case (401, _): return CoreError.signInRequired
        case (_, "reviewer_only"), (_, "staff_only"): return ReviewError.notStaff
        case (403, "passkey_required") where !namesRefusals: return ReviewError.passkeyRequired
        case (_, "undo_expired"): return ReviewError.undoExpired
        case (_, "senior_only") where !namesRefusals: return ReviewError.seniorOnly
        case (409, "too_many") where !namesRefusals: return ReviewError.tooMany
        case (_, "claimed"): return ReviewError.claimedByOther(name: body?.assignedToName)
        case _ where namesRefusals && AdminRefusal.known.contains(code): return AdminRefusal(code: code)
        case (409, _):
            return ReviewError.alreadyDecided(decision: body?.decision, byName: body?.decidedByName, at: body?.decidedAt)
        case (403, _): return CoreError.forbidden
        case (404, "feature_off"): return CoreError.featureOff
        case (404, _): return CoreError.notFound
        default: return CoreError.http(status: status)
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try decoder.decode(Envelope<T>.self, from: data).result
        } catch {
            UnreadableAnswers.note(type, error)
            throw CoreError.decoding
        }
    }
}
