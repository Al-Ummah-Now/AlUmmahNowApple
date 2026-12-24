import Foundation

/// admin-api's users and channels (`/api/content`) and the verified label (`/api/channels/:id/verification`).
public struct NativeAdminPeople: AdminPeopleServicing {
    private let adminAPI: URL
    private let http: AdminHTTP
    static let pageSize = 50

    public init(adminAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared) {
        self.adminAPI = adminAPI
        http = AdminHTTP(accounts: accounts, session: session, namesRefusals: true)
    }

    // MARK: Rows

    struct Page<Row: Decodable & Sendable>: Decodable, Sendable {
        let items: Kept<Row>
        let total: Int
    }

    struct User: Decodable, Sendable {
        struct Creator: Decodable, Sendable { let assignment: Assignment? }
        struct Assignment: Decodable, Sendable { let tierId: String? }
        struct Ban: Decodable, Sendable { let reason: String? }
        struct Counts: Decodable, Sendable {
            let videos: Int?
            let comments: Int?
        }

        let id: String
        let displayName: String?
        let userName: String?
        let email: String?
        let createdAt: String?
        let isBanned: Bool?
        let warningCount: Int?
        let creator: Creator?
        // Only of one person:
        let creatorTier: Assignment?
        let ban: Ban?
        let channels: Kept<Channel>?
        let counts: Counts?
        let emailLanguage: String?
    }

    struct Channel: Decodable, Sendable {
        struct Stats: Decodable, Sendable { let videos: Int? }
        struct Owner: Decodable, Sendable {
            let id: String
            let displayName: String?
            let userName: String?
            let email: String?
        }
        struct Suspension: Decodable, Sendable { let reason: String? }

        let id: String
        let name: String?
        let nameLocalized: [String: String]?
        let handle: String?
        let ownerId: String?
        let ownerEmail: String?
        let isVerified: Bool?
        let isSuspended: Bool?
        let isPrivate: Bool?
        let subscribers: Int?
        let views: Int?
        let createdAt: String?
        let openReports: Int?
        // Only of one channel:
        let stats: Stats?
        let owner: Owner?
        let suspension: Suspension?
    }

    struct Tier: Decodable, Sendable {
        let id: String
        let name: String
        let nameAr: String?
    }

    struct Tiers: Decodable, Sendable { let items: Kept<Tier> }

    // MARK: Reading

    private func query(_ text: String) -> [URLQueryItem] {
        let sort = [URLQueryItem(name: "sort", value: "newest"), URLQueryItem(name: "pageSize", value: "\(Self.pageSize)")]
        // The server refuses longer ones.
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        return text.isEmpty ? sort : [URLQueryItem(name: "q", value: text)] + sort
    }

    public func people(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminPerson> {
        async let names = tierNames(language)
        let page = try AdminHTTP.decode(
            Page<User>.self, try await http.send("GET", adminAPI, "/api/content/users", query: query(text)))
        let tiers = await names
        return AdminFound(items: page.items.rows.map { Self.person($0, tiers, language) }, total: page.total)
    }

    public func channels(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminChannel> {
        let page = try AdminHTTP.decode(
            Page<Channel>.self, try await http.send("GET", adminAPI, "/api/content/channels", query: query(text)))
        return AdminFound(items: page.items.rows.map { Self.channel($0, language) }, total: page.total)
    }

    /// IDs arrive from links too, and become a step of a path.
    private func path(_ start: String, _ id: String) throws -> String {
        guard ReviewID.isValid(id) else { throw CoreError.notFound }
        return start + id
    }

    public func person(_ id: String, _ language: AppLanguage) async throws -> AdminPerson {
        let path = try path("/api/content/users/", id)
        async let names = tierNames(language)
        let row = try AdminHTTP.decode(User.self, try await http.send("GET", adminAPI, path))
        return Self.person(row, await names, language)
    }

    public func channel(_ id: String, _ language: AppLanguage) async throws -> AdminChannel {
        let row = try AdminHTTP.decode(
            Channel.self, try await http.send("GET", adminAPI, try path("/api/content/channels/", id)))
        return Self.channel(row, language)
    }

    public func tiers(_ language: AppLanguage) async throws -> [AdminChoice] {
        // Without the counts, which read every profile.
        let data = try await http.send(
            "GET", adminAPI, "/api/content/creator-tiers", query: [URLQueryItem(name: "counts", value: "0")])
        return try AdminHTTP.decode(Tiers.self, data).items.rows.map { tier in
            AdminChoice(id: tier.id, name: language == .ar ? tier.nameAr.flatMap(Self.filled) ?? tier.name : tier.name)
        }
    }

    /// Without them a person still shows, with the tier's ID.
    private func tierNames(_ language: AppLanguage) async -> [String: String] {
        let tiers = (try? await tiers(language)) ?? []
        return Dictionary(tiers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private static func filled(_ text: String) -> String? { text.isEmpty ? nil : text }

    private static func person(_ row: User, _ tiers: [String: String], _ language: AppLanguage) -> AdminPerson {
        let handle = row.userName.flatMap(filled)
        let tier = (row.creatorTier ?? row.creator?.assignment)?.tierId
        let whole = row.counts.map { counts in
            AdminPerson.Whole(
                banReason: row.ban?.reason.flatMap(filled), videos: counts.videos ?? 0, comments: counts.comments ?? 0,
                channels: (row.channels?.rows ?? []).map { channel($0, language) },
                emailLanguage: row.emailLanguage.flatMap(AppLanguage.init(rawValue:)))
        }
        return AdminPerson(
            id: row.id, name: row.displayName.flatMap(filled) ?? handle ?? row.id, handle: handle,
            email: row.email.flatMap(filled), joined: AdminHTTP.date(row.createdAt), tier: tier.map { tiers[$0] ?? $0 },
            tierID: tier, isBanned: row.isBanned ?? false, warnings: row.warningCount ?? 0, whole: whole)
    }

    private static func channel(_ row: Channel, _ language: AppLanguage) -> AdminChannel {
        let owner =
            row.owner.map { owner in
                AdminChannel.Owner(
                    id: owner.id, name: owner.displayName.flatMap(filled) ?? owner.userName.flatMap(filled) ?? owner.id,
                    email: owner.email.flatMap(filled))
            } ?? row.ownerId.map { AdminChannel.Owner(id: $0, name: row.ownerEmail.flatMap(filled) ?? $0) }
        return AdminChannel(
            id: row.id,
            name: row.nameLocalized?[language.rawValue].flatMap(filled) ?? row.name.flatMap(filled) ?? row.id,
            handle: row.handle.flatMap(filled), subscribers: row.subscribers ?? 0, views: row.views ?? 0,
            isVerified: row.isVerified ?? false, isSuspended: row.isSuspended ?? false, isPrivate: row.isPrivate ?? false,
            openReports: row.openReports ?? 0, created: AdminHTTP.date(row.createdAt), videos: row.stats?.videos,
            owner: owner, suspensionReason: row.suspension?.reason.flatMap(filled))
    }

    // MARK: Changing

    private struct Pending: Decodable, Sendable { let status: String? }

    public func change(
        _ action: AdminAccountAction, _ id: String, choice: String?, text: String?, email: AppLanguage
    ) async throws -> AdminDecisionOutcome {
        let user = try path("/api/content/users/", id)
        let channel = "/api/content/channels/\(id)"
        var body: [String: Any] = [:]
        let request: (String, String)
        switch action {
        case .warn:
            guard let choice else { throw CoreError.decoding }
            body = ["reasonCode": choice, "locale": email.rawValue]
            body["note"] = text
            request = ("POST", user + "/warnings")
        case .tier:
            guard let choice else { throw CoreError.decoding }
            body = ["tierId": choice]
            body["reason"] = text
            request = ("PUT", user + "/creator-tier")
        case .ban, .suspend:
            body["reason"] = text
            request = ("POST", action == .ban ? user + "/ban" : channel + "/suspend")
        case .unban: request = ("POST", user + "/unban")
        case .restore: request = ("POST", channel + "/unsuspend")
        case .verify, .unverify:
            guard let text, action == .unverify || choice != nil else { throw CoreError.decoding }
            body = ["verified": action == .verify, "reason": text]
            if action == .verify { body["kind"] = choice }
            request = ("PUT", "/api/channels/\(id)/verification")
        }
        let data = try await http.send(request.0, adminAPI, request.1, body: body)
        // A tier may need a second person, by the site's own rules.
        guard action == .tier else { return .done }
        let answer = try? AdminHTTP.decode(Pending.self, data)
        return answer?.status == "pending_approval" ? .sentForApproval : .done
    }
}
