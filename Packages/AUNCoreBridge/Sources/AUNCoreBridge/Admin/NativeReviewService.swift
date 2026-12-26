import Foundation

/// admin-api's review routes over the private session, with the signed-in reviewer's bearer token. URLs and bodies
/// are never logged (a frame request names the review; a stream URL carries a signature).
public struct NativeReviewService: ReviewServicing, PushRegistering {
    let adminAPI: URL
    let videosAPI: URL
    let accounts: any AccountServicing
    let session: URLSession
    /// The whole app is for every member of staff; the review queue alone is for those who review.
    let servesAllStaff: Bool

    public init(
        adminAPI: URL, videosAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared,
        servesAllStaff: Bool = false
    ) {
        self.adminAPI = adminAPI
        self.videosAPI = videosAPI
        self.accounts = accounts
        self.session = session
        self.servesAllStaff = servesAllStaff
    }

    // MARK: Transport

    /// `/api/review/<id><suffix>`, refusing any id that is not a plain id (`ReviewID`).
    func reviewPath(_ id: String, _ suffix: String = "") throws -> String {
        guard ReviewID.isValid(id) else { throw CoreError.notFound }
        return "/api/review/\(id)\(suffix)"
    }

    func send(
        _ method: String, _ base: URL, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil
    ) async throws -> Data {
        try await AdminHTTP(accounts: accounts, session: session).send(method, base, path, query: query, body: body)
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try AdminHTTP.decode(type, data) }

    // MARK: ReviewServicing

    struct MeResult: Decodable {
        let userId: String?
        let displayName: String?
        let roles: [String]?
        let permissions: [String]?
    }

    public func profile() async throws -> StaffProfile {
        do {
            let me = try decode(MeResult.self, try await send("GET", adminAPI, "/api/me"))
            guard let id = me.userId else { throw CoreError.decoding }
            let profile = StaffProfile(
                userID: id, displayName: me.displayName, roles: me.roles ?? [], permissions: me.permissions ?? [])
            guard servesAllStaff || profile.isReviewer || profile.permissions.contains(where: { $0.hasPrefix("review:") }) else {
                throw ReviewError.notStaff
            }
            return profile
        } catch CoreError.notFound {
            // A server without `GET /api/me` yet: the queue itself answers whether this account is a reviewer.
            _ = try await queue(.actionNeeded, query: nil, cursor: nil)
            let account = try await accounts.activeAccount()
            return StaffProfile(userID: account?.id ?? "", displayName: account?.displayName, roles: ["content_reviewer"])
        } catch CoreError.forbidden {
            throw ReviewError.notStaff
        }
    }

    struct QueueResult: Decodable {
        let items: [ReviewItem]
        let nextCursor: String?
    }

    public func queue(_ tab: ReviewTab, query: String?, cursor: String?) async throws -> ReviewPage {
        var items = [URLQueryItem(name: "tab", value: tab.rawValue), URLQueryItem(name: "limit", value: "50")]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        do {
            let page = try decode(QueueResult.self, try await send("GET", adminAPI, "/api/review/queue", query: items))
            return ReviewPage(items: page.items, nextCursor: page.nextCursor)
        } catch CoreError.forbidden {
            throw ReviewError.notStaff
        }
    }

    struct Manifest: Decodable {
        struct Frame: Decodable {
            let key: String
            let atMs: Int
        }
        let frames: [Frame]
    }

    struct DetailResult: Decodable {
        let review: ReviewItem
        let findings: [ReviewFinding]?
        let history: [ReviewHistoryEntry]?
        let subject: ReviewSubject?
        /// The file that lists every frame, read like one of them.
        let manifestKey: String?
        let missed: [MissedFlag]?
        let clean: AnsweredBy?
        /// How many were answered; only its presence is read, which says that the server takes answers.
        let answers: Counts?

        struct Counts: Decodable {}
    }

    public func detail(_ id: String) async throws -> ReviewDetail {
        let result = try decode(DetailResult.self, try await send("GET", adminAPI, try reviewPath(id)))
        let findings = result.findings ?? []
        var item = result.review
        async let stream = stream(result.review, result.subject)
        async let manifest = manifest(id, result.manifestKey)
        if item.title == nil { item.title = result.subject?.title }
        return ReviewDetail(
            item: item, findings: findings, history: (result.history ?? []).filter { $0.id != id },
            subject: result.subject, frames: ReviewDetail.frames(findings: findings, manifest: await manifest),
            stream: await stream,
            answers: result.answers.map { _ in ReviewAnswers(missed: result.missed ?? [], clean: result.clean) })
    }

    /// What there is to watch, found the way the web admin does. The page opens without it too, and says so.
    private func stream(_ item: ReviewItem, _ subject: ReviewSubject?) async -> ReviewStream? {
        switch item.subjectType {
        case "livestream": return AdminHTTP.playable(subject?.playUrl).map { ReviewStream(url: $0) }
        case "video":
            do {
                let http = AdminHTTP(accounts: accounts, session: session)
                return ReviewStream(try await http.videoAddresses(adminAPI, item.subjectID))
            } catch {
                AUNLog.admin.error("No address for the video in review: \(type(of: error))")
                return nil
            }
        case "audio_track": return ReviewStream.audio(of: item.id)
        default: return nil
        }
    }

    private func manifest(_ id: String, _ key: String?) async -> [ReviewFrame] {
        guard let key else { return [] }
        do {
            let manifest = try JSONDecoder().decode(Manifest.self, from: try await media(id, key: key))
            return manifest.frames.map { ReviewFrame(key: $0.key, atMs: $0.atMs, flagged: false) }
        } catch {
            AUNLog.admin.error("The review's list of frames could not be read: \(type(of: error))")
            return []
        }
    }

    public func claim(_ id: String) async throws {
        _ = try await send("POST", adminAPI, try reviewPath(id, "/claim"), body: [:])
    }

    public func reveal(_ id: String, target: String) async throws {
        _ = try await send("POST", adminAPI, try reviewPath(id, "/reveal"), body: ["target": target])
    }

    struct DecisionBody: Decodable { let review: ReviewItem }

    public func decide(
        _ id: String, _ decision: ReviewDecision, reason: ReviewReason?, note: String?, version: Int?
    ) async throws -> DecisionResult {
        var body: [String: Any] = ["decision": decision.rawValue]
        if let reason { body["reasonCode"] = reason.rawValue }
        if let note, !note.isEmpty { body["note"] = String(note.prefix(1000)) }
        if let version { body["version"] = version }
        let result = try decode(DecisionBody.self, try await send("POST", adminAPI, try reviewPath(id, "/decision"), body: body))
        return DecisionResult(item: result.review)
    }

    public func media(_ id: String, key: String) async throws -> Data {
        try await send("GET", adminAPI, try reviewPath(id, "/media"), query: [URLQueryItem(name: "key", value: key)])
    }

    public func audio(_ id: String, _ range: Range<Int>) async throws -> MediaPart {
        let (data, http) = try await AdminHTTP(accounts: accounts, session: session).answer(
            "GET", adminAPI, try reviewPath(id, "/audio"),
            headers: ["Accept": "audio/mp4", "Range": "bytes=\(range.lowerBound)-\(range.upperBound - 1)"])
        // A server that does not cut files sends all of it.
        guard http.statusCode == 206 else { return MediaPart(range, of: data) }
        guard let total = http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) })
        else { throw CoreError.decoding }
        return MediaPart(data: data, total: total)
    }

    public func recordCapture(_ event: CaptureEvent, reviewID: String?, installID: String) async throws {
        var body: [String: Any] = ["event": event.rawValue, "installId": installID]
        if let reviewID { body["reviewId"] = reviewID }
        _ = try await send("POST", adminAPI, "/api/review/audit/capture", body: body)
    }

    // MARK: PushRegistering

    func devicePath(_ installID: String) throws -> String {
        guard ReviewID.isValid(installID) else { throw CoreError.notFound }
        return "/api/v1/devices/\(installID)"
    }

    public func register(installID: String, token: String, platform: String, locale: String, appVersion: String) async throws {
        let body: [String: Any] = [
            "app": "admin", "platform": platform, "provider": "apns", "token": token, "locale": locale,
            "appVersion": String(appVersion.prefix(32)),
        ]
        _ = try await send("PUT", videosAPI, try devicePath(installID), body: body)
    }

    public func unregister(installID: String) async throws {
        _ = try await send("DELETE", videosAPI, try devicePath(installID))
    }
}
