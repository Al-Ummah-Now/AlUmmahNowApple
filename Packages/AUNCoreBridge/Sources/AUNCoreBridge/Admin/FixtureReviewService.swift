import Foundation

/// The review queue in memory, for UI tests, previews and unit tests: no network, no real pushes, no AI.
///
/// `fx-conflict` is always decided first by "Amina" (a version conflict); `fx-minor` only exists for seniors, as on
/// the server; `fx-audio` is an audio track, in no list so that the counts stay as they are; `fx-recorded` has answers of
/// another reviewer. Decisions move items to History and can be undone while `undoUntil` has not passed.
public actor FixtureReviewService: ReviewServicing, PushRegistering {
    public enum Role: String, Sendable { case reviewer, senior, viewer, moderator, admin }

    private var open: [ReviewItem]
    private var decided: [ReviewItem]
    private let unlisted: [ReviewItem]
    private let recorded: [ReviewItem]
    private let passed: [ReviewItem]
    private var answers: [String: FlagAnswer] = [:]
    private var whole: [String: ReviewAnswers] = [:]
    private var written = 0
    private let role: Role
    private let now: @Sendable () -> Date
    public private(set) var reveals: [String] = []
    public private(set) var claims: [String] = []
    public private(set) var captures: [CaptureEvent] = []
    public private(set) var registeredInstalls: [String: String] = [:]
    public var offline = false

    public init(role: Role = .reviewer, offline: Bool = false, now: @escaping @Sendable () -> Date = Date.init) {
        self.role = role
        self.offline = offline
        self.now = now
        let start = now()
        func due(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
        var items = [
            ReviewItem(
                id: "fx-nsfw", subjectID: "v-nsfw", title: "Evening market walk", channelID: "c-1",
                channelName: "Old City Walks", channelTrust: "new", risk: 0.82, nsfw: true, holdCause: .nsfw,
                topCategory: "sexual", slaDueAt: due(3)),
            ReviewItem(
                id: "fx-risk", subjectID: "v-risk", title: "Charity drive update", channelID: "c-2",
                channelName: "Hope Relief", channelTrust: "trusted", risk: 0.41, holdCause: .risk,
                topCategory: "charity_scam", slaDueAt: due(12), picturesChecked: 62, picturesSkipped: 5),
            ReviewItem(
                id: "fx-conflict", subjectID: "v-conflict", title: "Ramadan recipes", channelID: "c-3",
                channelName: "Family Kitchen", channelTrust: "trusted", risk: 0.33, holdCause: .risk,
                topCategory: "misleading_metadata", slaDueAt: due(12)),
            ReviewItem(
                id: "fx-appeal", subjectID: "v-appeal", status: "appealed", title: "Debate night", channelID: "c-4",
                channelName: "Campus Voices", channelTrust: "warned", risk: 0.55, holdCause: .appeal,
                topCategory: "harassment", slaDueAt: due(25)),
        ]
        if role == .senior {
            items.insert(
                ReviewItem(
                    id: "fx-minor", subjectID: "v-minor", title: "Swimming for beginners", channelID: "c-5",
                    channelName: "Sports Club", channelTrust: "new", risk: 0.7, escalate: true, minor: true,
                    holdCause: .escalation, topCategory: "minor_present", slaDueAt: due(5)),
                at: 0)
        }
        open = items
        var dub = ReviewItem(
            id: "fx-audio", subjectID: "v-risk:t1a2b3c", title: "Charity drive update", channelID: "c-2",
            channelName: "Hope Relief", channelTrust: "trusted", risk: 0.41, holdCause: .risk,
            topCategory: "charity_scam", slaDueAt: due(12))
        dub.subjectType = "audio_track"
        unlisted = [dub]
        var earlier = ReviewItem(
            id: "fx-old", subjectID: "v-old", status: "approved", title: "Morning reminder", channelID: "c-2",
            channelName: "Hope Relief", risk: 0.2, holdCause: .risk, topCategory: "spam", slaDueAt: due(-60))
        earlier.decision = "approve"
        earlier.decidedAt = due(-50)
        earlier.decidedByName = "Yusuf Haddad"
        decided = [earlier]
        let arabic = FixtureLibrary.prefersArabic()
        recorded = Self.recorded(arabic, due(-90))
        passed = Self.passed(arabic, due(-30))
        let other = AnsweredBy(at: due(-45), isMine: false, name: arabic ? "أمينة صالح" : "Amina Saleh")
        answers["fx-recorded-f1"] = FlagAnswer(
            .wrong, reason: arabic ? "هذا هو حساب الجمعية نفسه." : "It is the charity’s own account.", by: other)
        whole["fx-recorded"] = ReviewAnswers(missed: [
            MissedFlag(
                id: "fx-missed", category: "spam", atMs: 41_000,
                note: arabic ? "يُقرأ رقم هاتف." : "A phone number is read out.", by: other)
        ])
    }

    private static func recorded(_ arabic: Bool, _ checked: Date) -> [ReviewItem] {
        var rows = [
            ReviewItem(
                id: "fx-recorded", subjectID: "v-recorded", status: "shadow",
                title: arabic ? "أين ذهبت تبرعات الشتاء" : "Where the winter donations went", channelID: "c-2",
                channelName: arabic ? "إغاثة الأمل" : "Hope Relief", channelTrust: "trusted", risk: 0.72, holdCause: .risk,
                topCategory: "charity_scam", route: "hold", picturesChecked: 62, picturesSkipped: 5),
            ReviewItem(
                id: "fx-recorded-2", subjectID: "v-recorded-2", status: "shadow",
                title: arabic ? "مناظرة في الجامعة" : "Debate at the university", channelID: "c-4",
                channelName: arabic ? "أصوات الطلاب" : "Campus Voices", channelTrust: "new", risk: 0.48, holdCause: .risk,
                topCategory: "harassment", route: "hold", picturesChecked: 40),
        ]
        for index in rows.indices { rows[index].checkedAt = checked.addingTimeInterval(Double(index) * -7200) }
        return rows
    }

    private static func passed(_ arabic: Bool, _ checked: Date) -> [ReviewItem] {
        var rows = [
            ReviewItem(
                id: "fx-passed", subjectID: "v-passed", status: "approved",
                title: arabic ? "تذكيرات رمضان" : "Ramadan reminders", channelID: "c-6",
                channelName: arabic ? "تذكيرات يومية" : "Daily Reminders", channelTrust: "trusted", risk: 0.02, route: "approve",
                picturesChecked: 48),
            ReviewItem(
                id: "fx-passed-2", subjectID: "v-passed-2", status: "approved",
                title: arabic ? "الصبر عند الشدائد" : "Patience in hardship", channelID: "c-7",
                channelName: arabic ? "كلمات طيبة" : "Kind Words", channelTrust: "new", risk: 0.05, route: "approve",
                picturesChecked: 31, picturesSkipped: 2),
        ]
        for index in rows.indices { rows[index].checkedAt = checked.addingTimeInterval(Double(index) * -5400) }
        return rows
    }

    public func setOffline(_ value: Bool) { offline = value }

    private func online() throws {
        // As a real request does: one asked by a cancelled task fails.
        try Task.checkCancellation()
        if offline { throw CoreError.offline }
    }

    public func profile() async throws -> StaffProfile {
        try online()
        switch role {
        case .viewer: throw ReviewError.notStaff
        case .reviewer: return StaffProfile(userID: "fx-reviewer", displayName: "Yusuf Haddad", roles: ["content_reviewer"])
        case .senior: return StaffProfile(userID: "fx-senior", displayName: "Huda Karim", roles: ["senior_reviewer"])
        case .moderator:
            return StaffProfile(
                userID: "fx-moderator", displayName: "Amina Saleh", roles: ["moderator"],
                permissions: ["review:decide", "auth_requests:read", "media:read", "features:read"])
        case .admin:
            return StaffProfile(
                userID: "fx-admin", displayName: "Huda Karim", roles: ["admin"],
                permissions: [
                    "review:decide", "contact:read", "contact:manage", "errors:read", "errors:manage", "ops:read",
                    "status:manage", "settings:manage", "media:manage", "newsletter:manage", "videos:categories",
                    "review_alerts:manage",
                ])
        }
    }

    public func queue(_ tab: ReviewTab, query: String?, cursor: String?) async throws -> ReviewPage {
        try online()
        let source =
            switch tab {
            case .actionNeeded: open
            case .history: decided.sorted { ($0.decidedAt ?? .distantPast) > ($1.decidedAt ?? .distantPast) }
            case .recorded: recorded
            case .passed: passed
            }
        let q = (query ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let items =
            q.isEmpty
            ? source
            : source.filter { item in
                [item.title, item.channelName, item.topCategory, item.holdCause?.rawValue].compactMap { $0 }
                    .contains { $0.lowercased().contains(q) }
            }
        return ReviewPage(items: items)
    }

    public func detail(_ id: String) async throws -> ReviewDetail {
        try online()
        guard let item = (open + decided + recorded + passed + unlisted).first(where: { $0.id == id }) else {
            throw CoreError.notFound
        }
        let isAudio = item.subjectType == "audio_track"
        let findings = Self.findings(item, isAudio: isAudio, arabic: FixtureLibrary.prefersArabic()).map { finding in
            var finding = finding
            finding.answer = answers[finding.id]
            if finding.id == "fx-recorded-f4", finding.answer == nil {
                finding.earlierAnswer = FlagAnswer(
                    .wrong, by: AnsweredBy(at: now().addingTimeInterval(-86_400 * 9), isMine: true))
            }
            return finding
        }
        let manifest = (0..<(isAudio ? 0 : 4)).map {
            ReviewFrame(key: "review/\(item.subjectID)/r1/frame-0\($0)0.jpg", atMs: $0 * 10_000, flagged: false)
        }
        return ReviewDetail(
            item: item, findings: findings,
            history: [
                ReviewHistoryEntry(
                    id: "\(id)-h1", status: "approved", decision: "approve", decidedAt: now().addingTimeInterval(-86_400 * 7))
            ],
            subject: ReviewSubject(
                id: item.subjectID, title: item.title ?? "", description: Self.description(item, FixtureLibrary.prefersArabic()),
                tags: ["community"], duration: 312,
                track: isAudio ? ReviewTrack(label: "Français", language: "fr", kind: "dub") : nil),
            frames: ReviewDetail.frames(findings: findings, manifest: manifest),
            stream: isAudio ? .audio(of: id) : Self.clip().map { ReviewStream(url: $0) },
            answers: whole[id] ?? ReviewAnswers())
    }

    public func answer(_ id: String, _ findings: [String]?, _ verdict: FlagVerdict?, reason: String?) async throws -> [String] {
        let shown = try await detail(id).findings
        let asked = findings ?? shown.filter { $0.answer == nil }.map(\.id)
        guard Set(asked).isSubset(of: shown.map(\.id)) else { throw CoreError.notFound }
        for finding in asked { answers[finding] = verdict.map { FlagAnswer($0, reason: reason, by: me) } }
        return asked
    }

    public func saveMissed(_ id: String, _ draft: MissedFlag.Draft, replacing missed: String?) async throws -> MissedFlag {
        try online()
        guard let category = draft.category else { throw CoreError.notFound }
        written += 1
        let saved = MissedFlag(
            id: missed ?? "fx-missed-\(written)", category: category, atMs: draft.atMs,
            note: draft.note.isEmpty ? nil : draft.note, by: me)
        var all = whole[id] ?? ReviewAnswers()
        if let index = all.missed.firstIndex(where: { $0.id == saved.id }) {
            all.missed[index] = saved
        } else {
            all.missed.insert(saved, at: 0)
        }
        all.clean = nil
        whole[id] = all
        return saved
    }

    public func removeMissed(_ id: String, _ missed: String) async throws {
        try online()
        whole[id]?.missed.removeAll { $0.id == missed }
    }

    public func setClean(_ id: String, _ clean: Bool) async throws {
        try online()
        whole[id, default: ReviewAnswers()].clean = clean ? me : nil
    }

    private var me: AnsweredBy { AnsweredBy(at: now(), isMine: true) }

    public func claim(_ id: String) async throws {
        try online()
        claims.append(id)
        if let index = open.firstIndex(where: { $0.id == id }) {
            open[index].assignedTo = role == .senior ? "fx-senior" : "fx-reviewer"
        }
    }

    public func reveal(_ id: String, target: String) async throws {
        try online()
        reveals.append("\(id):\(target)")
    }

    public func decide(
        _ id: String, _ decision: ReviewDecision, reason: ReviewReason?, note: String?, version: Int?
    ) async throws -> DecisionResult {
        try online()
        if decision == .undo {
            guard let index = decided.firstIndex(where: { $0.id == id }) else { throw ReviewError.undoExpired }
            guard let until = decided[index].undoUntil, until > now() else { throw ReviewError.undoExpired }
            var item = decided.remove(at: index)
            item.status = item.holdCause == .appeal ? "appealed" : "in_review"
            item.decision = nil
            item.decidedAt = nil
            item.undoUntil = nil
            item.version = (item.version ?? 1) + 1
            open.append(item)
            open.sort { ($0.slaDueAt ?? .distantFuture) < ($1.slaDueAt ?? .distantFuture) }
            return DecisionResult(item: item)
        }
        guard let index = open.firstIndex(where: { $0.id == id }) else {
            throw ReviewError.alreadyDecided(decision: nil, byName: nil, at: nil)
        }
        if id == "fx-conflict" {
            throw ReviewError.alreadyDecided(decision: "approve", byName: "Amina", at: now().addingTimeInterval(-20))
        }
        if decision == .escalate {
            open[index].escalate = true
            open[index].holdCause = .escalation
            let item = open[index]
            if role != .senior { open.remove(at: index) }
            return DecisionResult(item: item)
        }
        var item = open.remove(at: index)
        item.status = decision == .approve ? "approved" : "rejected"
        item.decision = decision.rawValue
        item.decidedAt = now()
        item.decidedByName = role == .senior ? "Huda Karim" : "Yusuf Haddad"
        item.undoUntil = now().addingTimeInterval(600)
        item.version = (item.version ?? 1) + 1
        decided.append(item)
        return DecisionResult(item: item)
    }

    static func description(_ item: ReviewItem, _ arabic: Bool) -> String {
        if item.route == "approve" { return arabic ? "كلمات قصيرة لكل يوم." : "A few short words for every day." }
        return arabic ? "أين ذهبت تبرعات هذا الشهر، وكيف تشارك فيها." : "Where this month’s donations went, and how to join in."
    }

    /// One of each: words said, a picture, a description that was changed since, and a picture that is gone. The video
    /// itself is ten-second title cards, so the times are within it.
    private static func findings(_ item: ReviewItem, isAudio: Bool, arabic: Bool) -> [ReviewFinding] {
        // Nothing was found in what passed.
        guard item.route != "approve" else { return [] }
        let category = item.topCategory ?? "other"
        let top = ReviewFinding(
            id: "\(item.id)-f1", source: isAudio ? "transcript" : "frame", category: category, score: item.risk ?? 0.5,
            atMs: 42_000, mediaKey: isAudio ? nil : "review/\(item.subjectID)/r1/frame-042.jpg",
            rationale: isAudio ? nil : "A bank account number is shown on the screen.")
        guard item.id == "fx-risk" || item.id == "fx-recorded" || isAudio else {
            let other = ReviewFinding(
                id: "\(item.id)-f2", source: "metadata", category: "spam", score: 0.21,
                text: arabic ? "تبرّع الآن، لوقت محدود" : "Donate now, limited time")
            return [top, other]
        }
        let said = arabic ? "أرسل المبلغ إلى حسابي الخاص، وليس إلى الجمعية" : "send it to my own account, not to the charity"
        let passage =
            arabic
            ? "وصلنا هذا الأسبوع إلى أربعين عائلة. \(said)، وسأوصله بنفسي. جزاكم الله خيرًا على ما قدمتم."
            : "This week we reached forty families. If you want to help, \(said), and I will pass it on. Thank you all."
        let words = ReviewFinding(
            id: "\(item.id)-f3", source: "transcript", category: category, score: 0.91, atMs: 24_000, endMs: 29_000,
            text: passage, quote: said, isDecisive: true,
            rationale: "The speaker asks for money to a personal account instead of the charity’s.")
        let hurry = arabic ? "آخر فرصة، يُغلق الليلة" : "last chance, it closes tonight"
        let old = ReviewFinding(
            id: "\(item.id)-f4", source: "metadata", category: "spam", score: 0.64,
            text: arabic ? "تبرّع للشتاء: \(hurry)." : "Donate for winter: \(hurry).", quote: hurry, field: "description",
            rationale: "It presses people to give in a hurry.")
        let gone = ReviewFinding(id: "\(item.id)-f5", source: "thumbnail", category: "impersonation", score: 0.34)
        return isAudio ? [words, old] : [words, top, old, gone]
    }

    /// The title cards of the sample video, ten seconds each, from the start again after the last.
    private static let cards = ["ramadan", "seerah", "khutbah", "patience", "fiqh"]

    /// The sample video in the app's language: `cards`, without sound (`Resources/fixture-review.mp4`).
    static func clip(arabic: Bool = FixtureLibrary.prefersArabic()) -> URL? {
        Bundle.module.url(forResource: arabic ? "fixture-review" : "fixture-review-en", withExtension: "mp4")
    }

    /// What `clip` shows at the frame's second, the number at the end of its key.
    static func frame(_ key: String, arabic: Bool = FixtureLibrary.prefersArabic()) throws -> Data {
        guard let second = key.split(separator: "-").last.flatMap({ Int($0.prefix { $0.isNumber }) }),
            let card = FixtureLibrary.thumbnail(cards[second / 10 % cards.count], arabic: arabic)
        else { throw CoreError.notFound }
        return try Data(contentsOf: card)
    }

    public func media(_ id: String, key: String) async throws -> Data {
        try online()
        return try Self.frame(key)
    }

    public func audio(_ id: String, _ range: Range<Int>) async throws -> MediaPart {
        try online()
        guard unlisted.contains(where: { $0.id == id }), let clip = FixtureCatalogService.playableClip else {
            throw CoreError.notFound
        }
        return MediaPart(range, of: try Data(contentsOf: clip))
    }

    public func recordCapture(_ event: CaptureEvent, reviewID: String?, installID: String) async throws {
        captures.append(event)
    }

    public func register(installID: String, token: String, platform: String, locale: String, appVersion: String) async throws {
        registeredInstalls[installID] = token
    }

    public func unregister(installID: String) async throws {
        registeredInstalls[installID] = nil
    }
}
