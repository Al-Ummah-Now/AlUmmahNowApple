import Foundation

/// admin-api's queues, each read as it is on the web admin: what waits, one item, and the answer. Child-safety cases are
/// left out or withheld by the server; nothing here asks for them.
public struct NativeAdminDecisions: AdminDecisionServicing {
    let adminAPI: URL
    let http: AdminHTTP
    let review: any ReviewServicing
    /// How many of each kind are read; the page says when there are more.
    static let limit = 50

    public init(
        adminAPI: URL, accounts: any AccountServicing, review: any ReviewServicing,
        session: URLSession = PrivateMediaSession.shared
    ) {
        self.adminAPI = adminAPI
        self.review = review
        http = AdminHTTP(accounts: accounts, session: session, namesRefusals: true)
    }

    public func list(_ kind: AdminDecision.Kind, _ language: AppLanguage) async throws -> AdminDecisionList {
        switch kind {
        case .videos: try await videos()
        case .reports: try await reports()
        case .text: try await texts()
        case .appeals: try await appeals()
        case .kids: try await kids(language)
        case .access: try await access(language)
        case .approvals: try await approvals(language)
        case .messages: try await messages()
        case .categories: try await categories(language)
        }
    }

    public func detail(
        _ kind: AdminDecision.Kind, _ ref: String, _ language: AppLanguage
    ) async throws -> AdminDecision {
        switch kind {
        case .videos: Self.video(try await review.detail(ref).item)
        case .reports: try await report(ref)
        case .text: try await text(ref)
        case .appeals: try await appeal(ref)
        case .kids: try await kidsVideo(ref, language)
        case .access: try await accessRequest(ref, language)
        case .approvals: try await approval(ref, language)
        case .messages: try await message(ref)
        case .categories: try await suggestion(ref, language)
        }
    }

    public func video(_ item: AdminDecision) async throws -> [URL] {
        guard !item.isHeld, let id = item.videoID else { return [] }
        return try await http.videoAddresses(adminAPI, id)
    }

    public func decide(
        _ item: AdminDecision, _ answer: AdminAnswer, text: String?, choice: String?
    ) async throws -> AdminDecisionOutcome {
        let text = text.flatMap { $0.isEmpty ? nil : $0 }
        switch item.kind {
        // The review page decides these itself: it holds the claim and the version.
        case .videos: throw CoreError.notFound
        case .reports: try await decideReport(item, answer)
        case .text: try await decideText(item, answer)
        case .appeals: try await decideAppeal(item, answer)
        case .kids: try await decideKids(item, answer, category: choice)
        case .access: return try await decideAccess(item, answer, reason: text)
        case .approvals: try await decideApproval(item, answer, reason: text)
        case .messages: try await decideMessage(item, answer, reply: text)
        case .categories: try await decideCategory(item, answer, category: choice)
        }
        return .done
    }

    // MARK: Transport

    /// An ID from the server as one step of a path: whatever could reach another route is refused.
    static func step(_ id: String) throws -> String {
        let isBad = id.isEmpty || id.utf8.count > 300 || id == "." || id == ".." || id.contains { "/\\?#".contains($0) }
        guard !isBad else { throw CoreError.notFound }
        return id
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [(String, String)] = []) async throws -> T {
        try AdminHTTP.decode(
            type,
            try await http.send(
                "GET", adminAPI, "/api/\(path)", query: query.map { URLQueryItem(name: $0.0, value: $0.1) }))
    }

    @discardableResult
    func send(_ method: String = "POST", _ path: String, _ body: [String: Any] = [:]) async throws -> Data {
        try await http.send(method, adminAPI, "/api/\(path)", body: body)
    }

    // MARK: Videos in review

    private func videos() async throws -> AdminDecisionList {
        let page = try await review.queue(.actionNeeded, query: nil, cursor: nil)
        return AdminDecisionList(
            items: page.items.map(Self.video), total: page.nextCursor == nil ? page.items.count : nil)
    }

    static func video(_ item: ReviewItem) -> AdminDecision {
        AdminDecision(
            kind: .videos, ref: item.id, title: item.title ?? "", what: "video", by: item.channelName ?? "",
            reasons: item.topCategory.map { ["videos.\($0)"] } ?? [], since: item.createdAt, due: item.slaDueAt,
            score: item.risk)
    }
}

/// A list whose unreadable rows are left out: one row with a surprise in it must not hide the others.
struct Kept<Row: Decodable & Sendable>: Decodable, Sendable {
    let rows: [Row]

    private struct Skipped: Decodable {}

    init(from decoder: any Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var rows: [Row] = []
        while !list.isAtEnd {
            do {
                rows.append(try list.decode(Row.self))
            } catch {
                UnreadableAnswers.note(Row.self, error)
                _ = try list.decode(Skipped.self)
                AUNLog.admin.error("A row of a queue could not be read")
            }
        }
        self.rows = rows
    }
}

/// Somebody or something the server names.
struct AdminNamed: Decodable, Sendable {
    let id: String?
    let name: String?
}

extension AdminHTTP {
    /// Dates of the queues come as text; one that cannot be read must not hide its row.
    static func date(_ text: String?) -> Date? { text.flatMap { date($0) } }

    /// Milliseconds since 1970.
    static func date(milliseconds: Double?) -> Date? { milliseconds.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

// MARK: - Reports

extension NativeAdminDecisions {
    struct ReportedItem: Decodable, Sendable {
        let type: String
        let id: String
        let takenDown: Bool?
        let title: String?
        let parentId: String?
        let parentType: String?
        let channel: AdminNamed?
        let owner: AdminNamed?
    }

    struct ReportText: Decodable, Sendable {
        let reason: String?
        let description: String?
        let reporter: AdminNamed?
    }

    struct ReportGroup: Decodable, Sendable {
        struct Machine: Decodable, Sendable { let topScore: Double? }
        let item: ReportedItem
        let reportCount: Int
        let reasons: [String: Int]?
        let firstReportedAt: String?
        let latest: Kept<ReportText>?
        let ai: Machine?
    }

    struct ReportPage: Decodable, Sendable {
        let items: Kept<ReportGroup>
        let total: Int?
    }

    struct ReportDetail: Decodable, Sendable {
        struct Outcome: Decodable, Sendable {
            let action: String
            let available: Bool
        }
        let group: ReportGroup?
        let item: ReportedItem
        let open: Kept<ReportText>?
        let outcomes: [Outcome]?
    }

    private func reports() async throws -> AdminDecisionList {
        let page = try await get(
            ReportPage.self, "moderation/queue", [("sort", "oldest"), ("page", "1"), ("pageSize", "\(Self.limit)")])
        return AdminDecisionList(items: page.items.rows.map { Self.report($0, $0.item) }, total: page.total)
    }

    private static func report(
        _ group: ReportGroup, _ item: ReportedItem, texts: [ReportText]? = nil, outcomes: Set<String> = []
    ) -> AdminDecision {
        let texts = texts ?? group.latest?.rows ?? []
        let withheld = item.takenDown == true
        // A post cannot be hidden, so taking it down is its deletion.
        let takeDown = outcomes.contains("removed") || (item.type == "post" && outcomes.contains("deleted"))
        return AdminDecision(
            kind: .reports, ref: "\(item.type)-\(item.id)", title: withheld ? "" : item.title ?? "", what: item.type,
            by: item.owner?.name ?? "", place: item.type == "channel" ? nil : item.channel?.name,
            reasons: (group.reasons ?? [:]).sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "reports.\($0.key)" },
            evidence: texts.compactMap { text in
                text.description.flatMap { $0.isEmpty ? nil : ($0, text.reporter?.name) }
            }.enumerated().map { AdminDecision.Evidence(id: $0.offset, text: $0.element.0, by: $0.element.1) },
            since: AdminHTTP.date(group.firstReportedAt), reports: group.reportCount, score: group.ai?.topScore,
            isWithheld: withheld,
            answers: (takeDown ? [.takeDown] : []) + (outcomes.contains("dismissed") ? [.leaveUp] : []),
            moreAnswers: [("warning", AdminAnswer.warn), ("banned", .ban), ("deleted", .delete)].compactMap {
                outcomes.contains($0.0) && !($0.1 == .delete && item.type == "post") ? $0.1 : nil
            },
            sitePath: withheld ? nil : sitePath(item.type, item.id, parent: item.parentId, of: item.parentType))
    }

    private func report(_ ref: String) async throws -> AdminDecision {
        let (type, id) = try Self.reported(ref)
        let found = try await get(ReportDetail.self, "moderation/queue/items/\(type)/\(id)")
        // Without open reports somebody else has decided it.
        guard let group = found.group else { throw AdminRefusal(code: "already_closed") }
        return Self.report(
            group, found.item, texts: found.open?.rows,
            outcomes: Set((found.outcomes ?? []).filter(\.available).map(\.action)))
    }

    static func reported(_ ref: String) throws -> (type: String, id: String) {
        guard let dash = ref.firstIndex(of: "-") else { throw CoreError.notFound }
        return (try step(String(ref[..<dash])), try step(String(ref[ref.index(after: dash)...])))
    }

    private func decideReport(_ item: AdminDecision, _ answer: AdminAnswer) async throws {
        let (type, id) = try Self.reported(item.ref)
        let actions: [AdminAnswer: String] = [
            .takeDown: type == "post" ? "deleted" : "removed", .leaveUp: "dismissed", .warn: "warning", .ban: "banned",
            .delete: "deleted",
        ]
        guard let action = actions[answer] else { throw CoreError.notFound }
        try await send("POST", "moderation/queue/items/\(type)/\(id)/action", ["action": action])
    }

    /// Where the site shows it, after the language; nil for what has no page of its own.
    static func sitePath(_ type: String, _ id: String, parent: String? = nil, of parentType: String? = nil) -> String? {
        let pages = ["video": "video", "channel": "channels", "playlist": "playlist", "post": "post", "livestream": "live"]
        let place =
            type == "comment" ? (parentType ?? "video", parent) : type == "live_chat" ? ("livestream", parent) : (type, id)
        guard let page = pages[place.0], let id = place.1, (try? step(id)) != nil else { return nil }
        return "\(page)/\(id)"
    }
}

// MARK: - Comments, posts and chat

extension NativeAdminDecisions {
    struct TextItem: Decodable, Sendable {
        struct Place: Decodable, Sendable {
            let kind: String?
            let id: String?
            let name: String?
        }
        let id: String
        let surface: String?
        let subjectType: String?
        let subjectId: String?
        let subjectLabel: String?
        let place: Place?
        let author: AdminNamed?
        let channel: AdminNamed?
        let category: String?
        let score: Double?
        let state: String?
        let canHide: Bool?
        let createdAt: String?
        /// The words the flag is about, the check's sentence, and the text the flag was made on.
        let quote: String?
        let rationale: String?
        let checkedText: String?
    }

    struct TextPage: Decodable, Sendable {
        let items: Kept<TextItem>
        let total: Int?
    }

    struct TextDetail: Decodable, Sendable {
        struct Content: Decodable, Sendable {
            let text: String?
            let hidden: Bool?
            let canHide: Bool?
        }
        let content: Content?
        let item: TextItem?
    }

    private func texts() async throws -> AdminDecisionList {
        let page = try await get(TextPage.self, "moderation/ai/queue", [("tab", "action"), ("limit", "\(Self.limit)")])
        return AdminDecisionList(items: page.items.rows.map { Self.text($0) }, total: page.total)
    }

    private static func text(_ item: TextItem, content: TextDetail.Content? = nil, isWhole: Bool = false) -> AdminDecision {
        let words = content?.text ?? item.subjectLabel
        let canHide = content?.canHide ?? item.canHide ?? false
        let hidden = content?.hidden ?? (item.state == "hidden")
        return AdminDecision(
            kind: .text, ref: item.id, title: item.subjectLabel ?? words ?? "", what: item.surface,
            by: item.author?.name ?? "", place: item.place?.name ?? item.channel?.name,
            reasons: item.category.map { ["text.\($0)"] } ?? [],
            evidence: evidence(item, now: words),
            since: AdminHTTP.date(item.createdAt), score: item.score,
            answers: !isWhole
                ? [] : hidden && canHide ? [.keepHidden, .putBack] : canHide ? [.hide, .leaveUp] : [.agree, .leaveUp],
            seen: hidden ? "hidden" : "visible", sitePath: textPath(item))
    }

    /// What was written, with the words the check marked: in the text it read when that was changed since.
    static func evidence(_ item: TextItem, now: String?) -> [AdminDecision.Evidence] {
        let isEarlier = MarkedText.wasChanged(item.checkedText, now: now)
        let texts = isEarlier ? [item.checkedText] : [now, item.checkedText]
        let holding = texts.compactMap { $0 }.first { MarkedText($0, marking: item.quote) != nil }
        guard let text = holding ?? texts.compactMap({ $0 }).first ?? item.quote else { return [] }
        var lines = [
            AdminDecision.Evidence(id: 0, text: text, quote: item.quote, isEarlier: isEarlier, said: item.rationale)
        ]
        // The text as it is now, which is what an answer hides or leaves up.
        if isEarlier, let now { lines.append(AdminDecision.Evidence(id: 1, text: now, isNow: true)) }
        return lines
    }

    /// A post has its own page; a comment and a message are seen where they were written.
    private static func textPath(_ item: TextItem) -> String? {
        if item.subjectType != "post", let place = item.place, let kind = place.kind, let id = place.id {
            return sitePath(kind, id)
        }
        return item.subjectType.flatMap { type in item.subjectId.flatMap { sitePath(type, $0) } }
    }

    private func text(_ ref: String) async throws -> AdminDecision {
        let found = try await get(TextDetail.self, "moderation/ai/signals/\(try Self.step(ref))")
        guard let item = found.item else { throw CoreError.notFound }
        return Self.text(item, content: found.content, isWhole: true)
    }

    private func decideText(_ item: AdminDecision, _ answer: AdminAnswer) async throws {
        let path = "moderation/ai/signals/\(try Self.step(item.ref))"
        switch answer {
        // Hiding it also records that the check was right.
        case .hide: try await send("POST", "\(path)/visibility", ["hidden": true])
        case .keepHidden, .agree: try await send("POST", "\(path)/review", ["verdict": "agree"])
        case .leaveUp: try await send("POST", "\(path)/review", ["verdict": "disagree"])
        case .putBack: try await send("POST", "\(path)/review", ["verdict": "disagree", "restore": true])
        default: throw CoreError.notFound
        }
    }

    // MARK: Appeals

    struct AppealItem: Decodable, Sendable {
        let id: String
        let message: String?
        let author: AdminNamed?
        let createdAt: String?
        let item: TextItem?
    }

    struct AppealPage: Decodable, Sendable {
        let items: Kept<AppealItem>
        let total: Int?
    }

    private func appeals() async throws -> AdminDecisionList {
        do {
            let page = try await get(AppealPage.self, "moderation/appeals", [("tab", "action"), ("limit", "\(Self.limit)")])
            return AdminDecisionList(items: page.items.rows.map { Self.appeal($0) }, total: page.total)
        } catch CoreError.notFound {
            // A server from before this queue.
            return AdminDecisionList(items: [], total: 0)
        }
    }

    private static func appeal(_ appeal: AppealItem, isWhole: Bool = false) -> AdminDecision {
        let words = appeal.item?.subjectLabel
        let said = [(appeal.message, appeal.author?.name), (words, nil)].compactMap { text, by in text.map { ($0, by) } }
        return AdminDecision(
            kind: .appeals, ref: appeal.id, title: words ?? appeal.message ?? "", what: appeal.item?.surface,
            by: appeal.author?.name ?? "", place: appeal.item?.place?.name ?? appeal.item?.channel?.name,
            reasons: appeal.item?.category.map { ["text.\($0)"] } ?? [],
            evidence: said.enumerated().map {
                AdminDecision.Evidence(id: $0.offset, text: $0.element.0, by: $0.element.1)
            },
            since: AdminHTTP.date(appeal.createdAt), score: appeal.item?.score,
            // Without its check the site can no longer show it again.
            answers: !isWhole ? [] : appeal.item == nil ? [.keepHidden] : [.putBack, .keepHidden],
            sitePath: appeal.item.flatMap(textPath))
    }

    private func appeal(_ ref: String) async throws -> AdminDecision {
        Self.appeal(try await get(AppealItem.self, "moderation/appeals/\(try Self.step(ref))"), isWhole: true)
    }

    private func decideAppeal(_ item: AdminDecision, _ answer: AdminAnswer) async throws {
        let outcomes: [AdminAnswer: String] = [.putBack: "overturned", .keepHidden: "upheld"]
        guard let outcome = outcomes[answer] else { throw CoreError.notFound }
        try await send("POST", "moderation/appeals/\(try Self.step(item.ref))/decision", ["outcome": outcome])
    }
}
