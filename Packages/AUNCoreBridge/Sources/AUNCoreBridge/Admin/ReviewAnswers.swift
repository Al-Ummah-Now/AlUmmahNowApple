import Foundation

// What people answer about a review (AlUmmahNow `apps/admin-api/src/lib/review/answers.ts`): whether each finding is right
// or wrong, what the check missed, and that it missed nothing. An answer never changes the video.

public enum FlagVerdict: String, CaseIterable, Sendable, Hashable { case right, wrong }

/// Who gave an answer, and when.
public struct AnsweredBy: Hashable, Sendable, Decodable {
    public var at: Date?
    public var isMine: Bool
    private var name: String?
    private var nameEn: String?
    private var nameAr: String?

    enum CodingKeys: String, CodingKey {
        case at = "answered_at"
        case isMine = "answered_by_me"
        case name = "answered_by_name"
        case nameEn = "answered_by_name_en"
        case nameAr = "answered_by_name_ar"
    }

    public init(at: Date?, isMine: Bool, name: String? = nil) {
        self.at = at
        self.isMine = isMine
        self.name = name
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decodeIfPresent(Date.self, forKey: .at)
        isMine = c.d1Flag(.isMine) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name)
        nameEn = try c.decodeIfPresent(String.self, forKey: .nameEn)
        nameAr = try c.decodeIfPresent(String.self, forKey: .nameAr)
    }

    /// Nil when the server does not know who it was.
    public func name(_ language: AppLanguage) -> String? {
        [language == .ar ? nameAr : nameEn, name].compactMap { $0 }.first { !$0.isEmpty }
    }
}

/// An answer about one finding.
public struct FlagAnswer: Hashable, Sendable, Decodable {
    public var verdict: FlagVerdict
    public var reason: String?
    public var by: AnsweredBy

    enum CodingKeys: String, CodingKey {
        case verdict = "answer"
        case reason
    }

    public init(_ verdict: FlagVerdict, reason: String? = nil, by: AnsweredBy) {
        self.verdict = verdict
        self.reason = reason
        self.by = by
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode(String.self, forKey: .verdict)
        guard let verdict = FlagVerdict(rawValue: raw) else { throw CoreError.decoding }
        self.verdict = verdict
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        by = try AnsweredBy(from: decoder)
    }
}

/// Something in the video that the check did not find.
public struct MissedFlag: Identifiable, Hashable, Sendable, Decodable {
    /// What a reviewer writes down.
    public struct Draft: Hashable, Sendable {
        public var category: String?
        public var atMs: Int?
        public var note: String

        public init(category: String? = nil, atMs: Int? = nil, note: String = "") {
            self.category = category
            self.atMs = atMs
            self.note = note
        }
    }

    /// Child safety is not among them: it is told to a super admin.
    public static let categories = [
        "sexual", "gore", "disturbing", "sexual_explicit_language", "hate", "sectarian_hate", "violent_extremism",
        "harassment", "charity_scam", "spam", "impersonation", "misinfo_health", "self_harm", "other",
    ]

    public var id: String
    public var category: String
    public var atMs: Int?
    public var note: String?
    public var by: AnsweredBy

    enum CodingKeys: String, CodingKey {
        case id, category, note
        case atMs = "at_ms"
    }

    public init(id: String, category: String, atMs: Int? = nil, note: String? = nil, by: AnsweredBy) {
        self.id = id
        self.category = category
        self.atMs = atMs
        self.note = note
        self.by = by
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        category = try c.decode(String.self, forKey: .category)
        atMs = try c.decodeIfPresent(Int.self, forKey: .atMs)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        by = try AnsweredBy(from: decoder)
    }

    public var draft: Draft { Draft(category: category, atMs: atMs, note: note ?? "") }

    /// Where to start playing: a little before it, as for a finding.
    public var playMs: Int? { atMs.map { max(0, $0 - ReviewFinding.lead) } }
}

/// The answers about a review as a whole.
public struct ReviewAnswers: Hashable, Sendable {
    public var missed: [MissedFlag]
    /// Who said that nothing was missed.
    public var clean: AnsweredBy?

    public init(missed: [MissedFlag] = [], clean: AnsweredBy? = nil) {
        self.missed = missed
        self.clean = clean
    }
}

extension ReviewDetail {
    public func count(_ verdict: FlagVerdict) -> Int { findings.count { $0.answer?.verdict == verdict } }
    public var unanswered: Int { findings.count { $0.answer == nil } }

    /// "Nothing was missed" can be said of a video the check let through, once.
    public var mayBeClean: Bool {
        guard let answers else { return false }
        return item.route == "approve" && answers.clean == nil && answers.missed.isEmpty
    }
}

extension NativeReviewService {
    /// What the server keeps of a reason or a note.
    static let longest = 500

    struct Answered: Decodable {
        struct Finding: Decodable { let id: String }
        let findings: [Finding]
    }

    public func answer(
        _ id: String, _ findings: [String]?, _ verdict: FlagVerdict?, reason: String?
    ) async throws -> [String] {
        var body: [String: Any] = ["findings": findings ?? "all", "answer": verdict.map { $0.rawValue as Any } ?? NSNull()]
        if let reason, !reason.isEmpty { body["reason"] = String(reason.prefix(Self.longest)) }
        let data = try await send("PUT", adminAPI, try reviewPath(id, "/answers"), body: body)
        return try decode(Answered.self, data).findings.map(\.id)
    }

    public func saveMissed(_ id: String, _ draft: MissedFlag.Draft, replacing missed: String?) async throws -> MissedFlag {
        guard let category = draft.category else { throw CoreError.notFound }
        var body: [String: Any] = ["category": category, "atMs": draft.atMs.map { $0 as Any } ?? NSNull()]
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { body["note"] = String(note.prefix(Self.longest)) }
        let path = try missed.map { try missedPath(id, $0) } ?? reviewPath(id, "/missed")
        return try decode(
            MissedFlag.self, try await send(missed == nil ? "POST" : "PUT", adminAPI, path, body: body))
    }

    public func removeMissed(_ id: String, _ missed: String) async throws {
        _ = try await send("DELETE", adminAPI, try missedPath(id, missed))
    }

    public func setClean(_ id: String, _ clean: Bool) async throws {
        _ = try await send("PUT", adminAPI, try reviewPath(id, "/clean"), body: ["clean": clean])
    }

    private func missedPath(_ id: String, _ missed: String) throws -> String {
        guard ReviewID.isValid(missed) else { throw CoreError.notFound }
        return try reviewPath(id, "/missed/\(missed)")
    }
}
