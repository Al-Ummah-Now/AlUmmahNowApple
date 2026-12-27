import Foundation

/// Requests with `Authorization: Bearer`, the optional `channelId` header and the server's error body.
struct StudioHTTPClient: Sendable {
    enum Method: String { case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE" }

    static let proofHeader = "X-AUN-Native-Proof"
    static let proofRequired = "native_proof_required"

    let baseURL: URL
    let accounts: any AccountServicing
    let session: URLSession
    /// Writes carry the account's native attestation proof when there is one; a `403 native_proof_required` is retried
    /// once with a fresh proof.
    var proofs: (any NativeProofProviding)?

    init(baseURL: URL, accounts: any AccountServicing, session: URLSession, proofs: (any NativeProofProviding)? = nil) {
        self.baseURL = baseURL
        self.accounts = accounts
        self.session = session
        self.proofs = proofs
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let millis = try? container.decode(Double.self) { return Date(timeIntervalSince1970: millis / 1000) }
            let text = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
            return try Date.ISO8601FormatStyle().parse(text)
        }
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            // UTC with a Z, as the server's ISO date-time validation expects.
            try container.encode(
                date.ISO8601Format(
                    .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted)))
        }
        return encoder
    }()

    private struct ErrorBody: Decodable {
        let error: String?
        let code: String?
        let completed: Bool?
        let missing: [String]?
    }

    func token(for accountID: String?) async throws -> String? {
        if let owner = StudioUploadAccount.id {
            try Task.checkCancellation()
            guard accountID == nil || accountID == owner else { throw CoreError.cancelled }
            return try await accounts.uploadToken(for: owner)
        }
        return try await accounts.accessToken(for: accountID)
    }

    func request(
        _ method: Method, _ path: String, query: [URLQueryItem] = [], channelID: String? = nil, body: Data? = nil,
        contentType: String = "application/json", accountID: String? = nil
    ) async throws -> URLRequest {
        guard let url = SafeInput.resolveSameOrigin(base: baseURL, path: path, query: query) else {
            throw CoreError.notFound
        }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setAUNClient()
        guard let token = try await token(for: accountID) else { throw CoreError.signInRequired }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let channelID {
            guard SafeInput.isSafeHeaderValue(channelID) else { throw CoreError.invalid("channelId") }
            request.setValue(channelID, forHTTPHeaderField: "channelId")
        }
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        }
        return request
    }

    func send<T: Decodable>(
        _ method: Method, _ path: String, query: [URLQueryItem] = [], channelID: String? = nil, body: (any Encodable)? = nil,
        accountID: String? = nil, refusals: Set<String> = [], as type: T.Type
    ) async throws -> T {
        let data = try await sendRaw(
            method, path, query: query, channelID: channelID, body: body, accountID: accountID, refusals: refusals)
        do {
            return try Self.decoder.decode(type, from: data)
        } catch {
            AUNLog.network.error("Decoding \(path, privacy: .public) failed: \(error)")
            UnreadableAnswers.note(type, error)
            throw CoreError.decoding
        }
    }

    /// `refusals`: codes this route refuses with that its caller has words for, thrown as `CoreError.refused` whatever
    /// their status.
    @discardableResult
    func sendRaw(
        _ method: Method, _ path: String, query: [URLQueryItem] = [], channelID: String? = nil, body: (any Encodable)? = nil,
        accountID: String? = nil, idempotencyKey: UUID? = nil, refusals: Set<String> = []
    ) async throws -> Data {
        let encoded = try body.map { try Self.encoder.encode($0) }
        var request = try await request(method, path, query: query, channelID: channelID, body: encoded, accountID: accountID)
        if let idempotencyKey { request.setValue(idempotencyKey.uuidString, forHTTPHeaderField: "Idempotency-Key") }
        return try await perform(request, method, path, accountID: accountID, refusals: refusals)
    }

    /// A raw body (a file's bytes), sent with its exact `Content-Length`.
    @discardableResult
    func sendBytes(
        _ method: Method, _ path: String, query: [URLQueryItem] = [], channelID: String? = nil, bytes: Data,
        contentType: String = "application/octet-stream"
    ) async throws -> Data {
        try await perform(
            request(method, path, query: query, channelID: channelID, body: bytes, contentType: contentType), method, path)
    }

    private func perform(
        _ request: URLRequest, _ method: Method, _ path: String, accountID: String? = nil, refusals: Set<String> = []
    ) async throws -> Data {
        // Proofs are per account: the server binds a proof to the first account that sends it.
        var account: String?
        if method != .get && proofs != nil {
            account = StudioUploadAccount.id ?? accountID
            if account == nil { account = try? await accounts.activeAccount()?.id }
        }
        var (data, response) = try await exchange(request, account: account, fresh: false, accountID: accountID)
        if let account, (response as? HTTPURLResponse)?.statusCode == 403, Self.needsProof(data) {
            AUNLog.network.info("\(method.rawValue, privacy: .public) \(path, privacy: .public): new native proof, retrying once")
            (data, response) = try await exchange(request, account: account, fresh: true, accountID: accountID)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = try? Self.decoder.decode(ErrorBody.self, from: data)
            AUNLog.network.error(
                "\(method.rawValue, privacy: .public) \(path, privacy: .public) failed: \(status) \(body?.code ?? "", privacy: .public)"
            )
            if let code = body?.code, refusals.contains(code) { throw CoreError.refused(Refusal(code: code)) }
            if let refusal = Refusal.parse(data) { throw CoreError.refused(refusal) }
            if status == 404 && body?.code == Refusal.featureOff { throw CoreError.featureOff }
            if status == 409 && path.hasPrefix("/api/videos/upload/resume/") && body?.completed == true {
                throw UploadAlreadyCompleted()
            }
            switch status {
            case 401: throw CoreError.signInRequired
            case 403: throw CoreError.forbidden
            case 404: throw CoreError.notFound
            case 409: throw CoreError.conflict(body?.error ?? body?.code ?? "", missing: body?.missing ?? [])
            case 400, 422: throw CoreError.invalid(body?.error ?? "")
            default: throw CoreError.http(status: status)
            }
        }
        return data
    }

    private func exchange(
        _ base: URLRequest, account: String?, fresh: Bool, accountID: String?
    ) async throws -> (Data, URLResponse) {
        var request = base
        if let account, let proofs, let proof = await proofs.proof(account: account, fresh: fresh) {
            request.setValue(proof, forHTTPHeaderField: Self.proofHeader)
        }
        try Task.checkCancellation()
        if StudioUploadAccount.id == nil, let accountID, try await accounts.activeAccount()?.id != accountID {
            throw CoreError.cancelled
        }
        do {
            return try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost].contains(error.code) {
            throw CoreError.offline
        }
    }

    /// The server's answer for a protected write without a valid proof (`code` and `error` both say it).
    static func needsProof(_ data: Data) -> Bool {
        guard let body = try? decoder.decode(ErrorBody.self, from: data) else { return false }
        return body.code == proofRequired || body.error == proofRequired
    }
}

/// Inherited by an upload’s TUS, rendition, publish and failure-report requests.
public enum StudioUploadAccount {
    @TaskLocal public static var id: String?
}
