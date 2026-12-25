import Foundation

// The queues of requests, messages and the kids check; reports and texts are in NativeAdminDecisions.swift.

// MARK: - Kids check

extension NativeAdminDecisions {
    struct Category: Decodable, Sendable {
        let value: String
        let label: LocalizedText
        let retired: Bool?
        let kids: Bool?

        func choice(_ language: AppLanguage) -> AdminDecision.Choice {
            AdminDecision.Choice(id: value, name: label.value(for: language, fallback: label.en ?? value))
        }
    }

    struct KidsVideo: Decodable, Sendable {
        struct Reason: Decodable, Sendable {
            let code: String
            let quote: String?
            let atMs: Double?
        }
        struct Video: Decodable, Sendable {
            let title: String?
            let titleLocalized: LocalizedText?
            let thumbnailUrl: String?
            let category: String?
            let kidsCategory: Bool?
            let ageRestricted: Bool?
        }
        let videoId: String
        let category: String?
        let held: Bool?
        let contentKey: String?
        let reasons: Kept<Reason>?
        let title: String?
        let titleLocalized: LocalizedText?
        let thumbnailUrl: String?
        let channelName: String?
        /// Sent to child safety, and this account may not see more.
        let restricted: Bool?
        let askedAt: Double?
        let updatedAt: Double?
        /// The detail's.
        let video: Video?
        let categories: [Category]?
    }

    struct KidsPage: Decodable, Sendable {
        let items: Kept<KidsVideo>
        let total: Int?
    }

    func kids(_ language: AppLanguage) async throws -> AdminDecisionList {
        let page = try await get(
            KidsPage.self, "review/kids", [("view", "decide"), ("limit", "\(Self.limit)"), ("offset", "0")])
        return AdminDecisionList(items: page.items.rows.map { Self.kids($0, language) }, total: page.total)
    }

    private static func kids(_ item: KidsVideo, _ language: AppLanguage, isWhole: Bool = false) -> AdminDecision {
        let restricted = item.restricted == true
        let isHeld = restricted || item.held == true
        let title = item.video?.titleLocalized?.text(for: language) ?? item.titleLocalized?.text(for: language)
        let reasons = item.reasons?.rows ?? []
        // A held video is a senior reviewer's; the server says the same to anyone else.
        let canAnswer = isWhole && !restricted && item.contentKey != nil
        let suitable = item.video?.ageRestricted == true ? [] : [AdminAnswer.suitable]
        var codes: [String] = []
        for reason in reasons where !codes.contains("kids.\(reason.code)") { codes.append("kids.\(reason.code)") }
        return AdminDecision(
            kind: .kids, ref: item.videoId, title: restricted ? "" : title ?? item.video?.title ?? item.title ?? "",
            what: "video", by: item.channelName ?? "", reasons: codes,
            evidence: reasons.filter { $0.quote?.isEmpty == false || $0.atMs != nil }.enumerated().map {
                AdminDecision.Evidence(
                    id: $0.offset, text: $0.element.quote ?? "", seconds: $0.element.atMs.map { $0 / 1000 },
                    reason: "kids.\($0.element.code)")
            },
            since: AdminHTTP.date(milliseconds: item.askedAt ?? item.updatedAt), isWithheld: restricted,
            isHeld: isHeld, videoID: isWhole && !isHeld ? item.videoId : nil,
            answers: canAnswer ? suitable + [.notSuitable] : [], moreAnswers: canAnswer ? [.checkAgain, .chooseOther] : [],
            choices: (item.categories ?? []).filter { $0.kids != true && $0.retired != true }.map { $0.choice(language) },
            closed: isWhole && restricted ? "senior" : nil, seen: item.contentKey,
            picture: isHeld ? nil : (item.video?.thumbnailUrl ?? item.thumbnailUrl).flatMap(Self.picture),
            sitePath: restricted ? nil : sitePath("video", item.videoId))
    }

    /// A picture's address, if it is a public https one.
    static func picture(_ address: String) -> URL? {
        URL(string: address).flatMap { SafeInput.isSafeNetworkURL($0) ? $0 : nil }
    }

    func kidsVideo(_ ref: String, _ language: AppLanguage) async throws -> AdminDecision {
        Self.kids(try await get(KidsVideo.self, "review/kids/\(try Self.step(ref))"), language, isWhole: true)
    }

    func decideKids(_ item: AdminDecision, _ answer: AdminAnswer, category: String?) async throws {
        let path = "review/kids/\(try Self.step(item.ref))"
        switch answer {
        case .suitable, .notSuitable:
            try await send("POST", "\(path)/decision", ["suitable": answer == .suitable, "contentKey": item.seen ?? ""])
        case .checkAgain: try await send("POST", "\(path)/recheck")
        case .chooseOther:
            guard let category else { throw CoreError.notFound }
            try await send("POST", "\(path)/move", ["category": category])
        default: throw CoreError.notFound
        }
    }
}

// MARK: - Requests to publish

extension NativeAdminDecisions {
    struct AccessRequest: Decodable, Sendable {
        let id: String
        let name: String?
        let about: String?
        let status: String?
        let createdAt: String?
        let displayName: String?
        let userName: String?
        let tierName: String?
        let tierNameAr: String?
        let currentTierName: String?
        let currentTierNameAr: String?
    }

    struct AccessPage: Decodable, Sendable {
        let items: Kept<AccessRequest>
        let pending: Int?
    }

    private struct AccessDetail: Decodable, Sendable { let request: AccessRequest }

    func access(_ language: AppLanguage) async throws -> AdminDecisionList {
        let page = try await get(
            AccessPage.self, "content/tier-requests", [("filter", "pending"), ("pageSize", "\(Self.limit)")])
        return AdminDecisionList(items: page.items.rows.map { Self.access($0, language) }, total: page.pending)
    }

    private static func access(_ request: AccessRequest, _ language: AppLanguage, isWhole: Bool = false) -> AdminDecision {
        func tier(_ en: String?, _ ar: String?) -> String? { LocalizedText(ar: ar).text(for: language) ?? en }
        let name = [request.displayName, request.name, request.userName].compactMap { $0 }.first { !$0.isEmpty }
        let isOpen = isWhole && request.status == "pending"
        return AdminDecision(
            kind: .access, ref: request.id, title: name ?? "", by: request.userName.map { "@\($0)" } ?? "",
            place: tier(request.currentTierName, request.currentTierNameAr),
            evidence: request.about.flatMap { $0.isEmpty ? nil : [AdminDecision.Evidence(id: 0, text: $0)] } ?? [],
            since: AdminHTTP.date(request.createdAt), proposal: tier(request.tierName, request.tierNameAr),
            answers: isOpen ? [.approve, .decline] : [], closed: isWhole && !isOpen ? "decided" : nil)
    }

    func accessRequest(_ ref: String, _ language: AppLanguage) async throws -> AdminDecision {
        let found = try await get(AccessDetail.self, "content/tier-requests/\(try Self.step(ref))")
        return Self.access(found.request, language, isWhole: true)
    }

    private struct Governed: Decodable, Sendable { let status: String? }

    func decideAccess(_ item: AdminDecision, _ answer: AdminAnswer, reason: String?) async throws -> AdminDecisionOutcome {
        guard answer == .approve || answer == .decline else { throw CoreError.notFound }
        let body: [String: Any] = answer == .decline ? ["reason": reason ?? NSNull()] : [:]
        let data = try await send("POST", "content/tier-requests/\(try Self.step(item.ref))/\(answer.rawValue)", body)
        // The site's rules may want a second person for a new tier.
        return (try? AdminHTTP.decode(Governed.self, data))?.status == "pending_approval" ? .sentForApproval : .done
    }
}

// MARK: - Approvals

extension NativeAdminDecisions {
    struct Approval: Decodable, Sendable {
        struct Can: Decodable, Sendable {
            let approve: Bool?
            let reject: Bool?
            let blocks: [String]?
        }
        let id: String
        let title: LocalizedText
        let status: String?
        let proposedBy: String?
        let proposedAt: String?
        let expiresAt: String?
        /// The detail's.
        let fields: Kept<ApprovalField>?
        let reason: String?
        let version: Int?
        let can: Can?
    }

    struct ApprovalField: Decodable, Sendable {
        let key: String
        let label: LocalizedText
        let kind: String
        let before: AdminValue?
        let after: AdminValue?
        let currency: String?
        let enumLabels: [String: LocalizedText]?

        var isShown: Bool { kind == "secret" || kind == "person" || before != after }
        var people: [String] { kind == "person" ? [before, after].flatMap { $0?.texts ?? [] } : [] }

        /// `names` are of the accounts the value has only the IDs of.
        func value(_ value: AdminValue?, _ language: AppLanguage, names: [String: String]) -> AdminDecision.Change.Value {
            guard let value, value != .none else { return .none }
            if kind == "secret" { return .secret }
            if kind == "bool", case .flag(let flag) = value { return .flag(flag) }
            if case .number(let number) = value {
                switch kind {
                case "money":
                    // In the currency's smallest unit.
                    let code = currency ?? "USD"
                    return .money(Decimal(number) / pow(10, Self.decimals(code)), currency: code)
                case "percent": return .percent(number / 100)
                case "bps": return .percent(number / 10_000)
                default: return .number(number)
                }
            }
            if kind == "date", let date = AdminHTTP.date(value.texts.first) { return .date(date) }
            let words = value.texts.map { text in
                if kind == "person" { return names[text] ?? "…" }
                guard let label = enumLabels?[text] else { return text }
                return label.value(for: language, fallback: label.en ?? text)
            }
            return words.isEmpty ? .none : .text(words.joined(separator: language == .ar ? "، " : ", "))
        }

        static func decimals(_ code: String) -> Int {
            ["JPY", "KRW", "VND", "CLP", "ISK", "UGX", "XAF", "XOF", "PYG", "RWF"].contains(code)
                ? 0 : ["KWD", "BHD", "OMR", "JOD", "IQD", "TND", "LYD"].contains(code) ? 3 : 2
        }
    }

    struct ApprovalPage: Decodable, Sendable {
        let items: Kept<Approval>
        let next: String?
    }

    private struct Names: Decodable, Sendable {
        let users: [String: AdminNamed]
    }

    /// Names for account IDs; without them the page still says what would change.
    private func names(_ ids: [String]) async -> [String: String] {
        let ids = Array(Set(ids.filter { $0 != "system" && !$0.isEmpty }).prefix(100))
        guard !ids.isEmpty,
            let data = try? await send("POST", "names", ["users": ids]),
            let names = try? AdminHTTP.decode(Names.self, data)
        else { return [:] }
        return names.users.compactMapValues(\.name)
    }

    func approvals(_ language: AppLanguage) async throws -> AdminDecisionList {
        let page = try await get(
            ApprovalPage.self, "workflows/requests", [("view", "waiting"), ("limit", "\(Self.limit)")])
        let names = await names(page.items.rows.compactMap(\.proposedBy))
        return AdminDecisionList(
            items: page.items.rows.map { Self.approval($0, language, names: names) },
            total: page.next == nil ? page.items.rows.count : nil)
    }

    private static func approval(
        _ request: Approval, _ language: AppLanguage, names: [String: String], isWhole: Bool = false
    ) -> AdminDecision {
        let changes = (request.fields?.rows ?? []).filter(\.isShown).enumerated().map { index, field in
            AdminDecision.Change(
                id: index, name: field.label.value(for: language, fallback: field.label.en ?? field.key),
                before: field.value(field.before, language, names: names),
                after: field.value(field.after, language, names: names))
        }
        let answers: [AdminAnswer] =
            (request.can?.approve == true ? [.approve] : []) + (request.can?.reject == true ? [.decline] : [])
        return AdminDecision(
            kind: .approvals, ref: request.id, title: request.title.value(for: language, fallback: request.title.en ?? ""),
            by: request.proposedBy.flatMap { names[$0] } ?? "",
            evidence: request.reason.flatMap { $0.isEmpty ? nil : [AdminDecision.Evidence(id: 0, text: $0)] } ?? [],
            changes: changes, since: AdminHTTP.date(request.proposedAt), due: AdminHTTP.date(request.expiresAt),
            answers: answers, closed: isWhole && answers.isEmpty ? request.can?.blocks?.first ?? "decided" : nil,
            seen: request.version.map(String.init))
    }

    func approval(_ ref: String, _ language: AppLanguage) async throws -> AdminDecision {
        let request = try await get(Approval.self, "workflows/requests/\(try Self.step(ref))")
        let people = (request.fields?.rows ?? []).flatMap(\.people) + [request.proposedBy].compactMap { $0 }
        return Self.approval(request, language, names: await names(people), isWhole: true)
    }

    func decideApproval(_ item: AdminDecision, _ answer: AdminAnswer, reason: String?) async throws {
        guard let version = item.seen.flatMap(Int.init) else { throw CoreError.notFound }
        let path = "workflows/requests/\(try Self.step(item.ref))"
        switch answer {
        case .approve: try await send("POST", "\(path)/approve", ["version": version])
        case .decline: try await send("POST", "\(path)/reject", ["version": version, "reason": reason ?? ""])
        default: throw CoreError.notFound
        }
    }
}

/// A value of any kind, as an approval's fields have them.
enum AdminValue: Decodable, Sendable, Equatable {
    case none, flag(Bool), number(Double), text(String), list([AdminValue]), other

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .none
        } else if let flag = try? value.decode(Bool.self) {
            self = .flag(flag)
        } else if let number = try? value.decode(Double.self) {
            self = .number(number)
        } else if let text = try? value.decode(String.self) {
            self = .text(text)
        } else if let list = try? value.decode([AdminValue].self) {
            self = .list(list)
        } else {
            self = .other
        }
    }

    var texts: [String] {
        switch self {
        case .text(let text): text.isEmpty ? [] : [text]
        case .number(let number): [Int(exactly: number).map { String($0) } ?? String(number)]
        case .list(let list): list.flatMap(\.texts)
        case .none, .flag, .other: []
        }
    }
}

// MARK: - Messages

extension NativeAdminDecisions {
    struct MessageItem: Decodable, Sendable {
        let id: String
        let topic: String?
        let name: String?
        let excerpt: String?
        let createdAt: String?
        let sendFailed: Bool?
    }

    struct MessagePage: Decodable, Sendable {
        let items: Kept<MessageItem>
        let total: Int?
    }

    struct MessageThread: Decodable, Sendable {
        struct Message: Decodable, Sendable {
            let id: String
            let status: String?
            let topic: String?
            let name: String?
            let message: String?
            let created_at: String?
            let notify_status: String?
            let ack_status: String?
        }
        struct Note: Decodable, Sendable {
            let id: String?
            let kind: String?
            let body: String?
            let email_status: String?
        }
        let message: Message
        let notes: Kept<Note>?

        /// The emails that failed, what the sender waits for first.
        var unsent: [AdminDecision.Unsent] {
            var unsent = (notes?.rows ?? []).filter { $0.kind == "reply" && $0.email_status == "failed" }
                .compactMap { note in note.id.map { AdminDecision.Unsent(.reply, note: $0) } }
            if message.ack_status == "failed" { unsent.append(.init(.ack)) }
            if message.notify_status == "failed" { unsent.append(.init(.notify)) }
            return unsent
        }
    }

    private struct Replied: Decodable, Sendable {
        struct Note: Decodable, Sendable { let email_status: String? }
        let note: Note?
    }

    func messages() async throws -> AdminDecisionList {
        let page = try await get(MessagePage.self, "contact/queue", [("tab", "action"), ("limit", "\(Self.limit)")])
        return AdminDecisionList(
            items: page.items.rows.map { item in
                AdminDecision(
                    kind: .messages, ref: item.id, title: item.excerpt ?? "", by: item.name ?? "",
                    reasons: item.topic.map { ["messages.\($0)"] } ?? [], since: AdminHTTP.date(item.createdAt),
                    isUnsent: item.sendFailed == true)
            }, total: page.total)
    }

    func message(_ ref: String) async throws -> AdminDecision {
        let thread = try await get(MessageThread.self, "contact/messages/\(try Self.step(ref))")
        let message = thread.message
        let words = message.message ?? ""
        // What staff wrote after it, so nobody answers twice.
        let said =
            [(words, message.name)]
            + (thread.notes?.rows ?? []).compactMap { note in
                note.body.map { ($0, nil) }
            }
        let isOpen = ["open", "in_progress"].contains(message.status ?? "open")
        // Closed, it is settled whatever became of its emails.
        let unsent = isOpen || message.status == "replied" ? thread.unsent : []
        let start = words.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return AdminDecision(
            kind: .messages, ref: message.id, title: String(start.prefix(120)), by: message.name ?? "",
            reasons: message.topic.map { ["messages.\($0)"] } ?? [],
            evidence: said.enumerated().map {
                AdminDecision.Evidence(id: $0.offset, text: $0.element.0, by: $0.element.1)
            },
            since: AdminHTTP.date(message.created_at), answers: isOpen ? [.reply, .close] : unsent.isEmpty ? [] : [.close],
            moreAnswers: isOpen ? [.spam] : [], closed: isOpen || !unsent.isEmpty ? nil : "decided",
            isUnsent: !unsent.isEmpty, unsent: unsent)
    }

    func decideMessage(_ item: AdminDecision, _ answer: AdminAnswer, reply: String?) async throws {
        let path = "contact/messages/\(try Self.step(item.ref))"
        switch answer {
        case .reply:
            guard let reply else { throw CoreError.notFound }
            let data = try await send("POST", "\(path)/reply", ["body": reply])
            // The reply is kept, but its email could not be handed over: it can be sent again.
            if (try? AdminHTTP.decode(Replied.self, data))?.note?.email_status == "failed" {
                throw AdminRefusal(code: "reply_not_sent")
            }
        case .close, .spam: try await send("PATCH", path, ["status": answer == .close ? "closed" : "spam"])
        case .sendAgain:
            for unsent in item.unsent {
                var body = ["kind": unsent.email.rawValue]
                body["noteId"] = unsent.note
                try await send("POST", "\(path)/retry", body)
            }
        default: throw CoreError.notFound
        }
    }
}

// MARK: - Categories

extension NativeAdminDecisions {
    struct Suggestion: Decodable, Sendable {
        struct Video: Decodable, Sendable {
            let title: String?
            let thumbnailUrl: String?
            let channelName: String?
        }
        let videoId: String
        let category: String?
        let confidence: Double?
        let updatedAt: Double?
        let video: Video?
    }

    struct SuggestionPage: Decodable, Sendable {
        let items: Kept<Suggestion>
        let total: Int?
        let canEdit: Bool?
    }

    private struct Categories: Decodable, Sendable { let categories: Kept<Category> }

    private struct Changed: Decodable, Sendable {
        struct Row: Decodable, Sendable { let ok: Bool? }
        let results: [Row]?
    }

    func categories(_ language: AppLanguage) async throws -> AdminDecisionList {
        async let page = get(
            SuggestionPage.self, "category-suggestions",
            [("view", "review"), ("limit", "\(Self.limit)"), ("offset", "0")])
        async let known = get(Categories.self, "video-categories")
        let choices = try await known.categories.rows.filter { $0.retired != true }.map { $0.choice(language) }
        let found = try await page
        return AdminDecisionList(
            items: found.items.rows.map { Self.suggestion($0, choices, canEdit: found.canEdit == true) }, total: found.total)
    }

    private static func suggestion(
        _ item: Suggestion, _ choices: [AdminDecision.Choice], canEdit: Bool
    ) -> AdminDecision {
        AdminDecision(
            kind: .categories, ref: item.videoId, title: item.video?.title ?? "", what: "video",
            by: item.video?.channelName ?? "", since: AdminHTTP.date(milliseconds: item.updatedAt), score: item.confidence,
            proposal: item.category.map { value in choices.first { $0.id == value }?.name ?? value },
            answers: canEdit ? (item.category == nil ? [] : [.accept]) + [.chooseOther] : [], choices: choices,
            closed: canEdit ? nil : "adminsOnly", picture: item.video?.thumbnailUrl.flatMap(Self.picture),
            sitePath: sitePath("video", item.videoId))
    }

    /// There is no request for one suggestion: the list has everything about it.
    func suggestion(_ ref: String, _ language: AppLanguage) async throws -> AdminDecision {
        guard let item = try await categories(language).items.first(where: { $0.ref == ref }) else {
            throw CoreError.notFound
        }
        return item
    }

    func decideCategory(_ item: AdminDecision, _ answer: AdminAnswer, category: String?) async throws {
        let data: Data
        switch answer {
        case .accept: data = try await send("POST", "category-suggestions/accept", ["videoIds": [item.ref]])
        case .chooseOther:
            guard let category else { throw CoreError.notFound }
            data = try await send("POST", "category-suggestions/set", ["videoIds": [item.ref], "category": category])
        default: throw CoreError.notFound
        }
        // One answer per video, each with its own result.
        guard try AdminHTTP.decode(Changed.self, data).results?.first?.ok == true else {
            throw AdminRefusal(code: "conflict")
        }
    }
}
