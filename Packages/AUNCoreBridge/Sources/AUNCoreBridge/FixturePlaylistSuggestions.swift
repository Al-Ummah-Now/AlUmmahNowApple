import Foundation

/// Hermetic suggested playlists: two numbered series, two topic groups and one set aside, and a Suggested row for the
/// fixture playlists. `mode` drives the empty, failed-load and failed-scan states.
public actor FixturePlaylistSuggestions: PlaylistSuggestServicing {
    public enum Mode: String, Sendable {
        case normal, empty, loadFailure, scanFailure
    }

    private var suggestionsByID: [String: PlaylistSuggestion] = [:]
    private var order: [String] = []
    private var dismissedIDs: Set<String> = []
    private var jobs: [String: PlaylistSuggestJob] = [:]
    private var scannedAt: Date?
    private var created: [CreatedPlaylist] = []
    private let mode: Mode

    public init(mode: Mode = .normal, now: Date = .now) {
        self.mode = mode
        guard mode != .empty else { return }
        scannedAt = now.addingTimeInterval(-2 * 3600)
        for suggestion in Self.seed() {
            suggestionsByID[suggestion.id] = suggestion
            order.append(suggestion.id)
            if suggestion.summary.dismissed { dismissedIDs.insert(suggestion.id) }
        }
    }

    /// The mode the UI tests and review shots ask for with `-AUNFixturePlaylistSuggest <mode>`.
    public static var launchMode: Mode {
        UserDefaults.standard.string(forKey: "AUNFixturePlaylistSuggest").flatMap(Mode.init(rawValue:)) ?? .normal
    }

    public var createdPlaylists: [CreatedPlaylist] { created }

    public func suggestions(channelID: String, status: PlaylistSuggestionStatus, cursor: String?) throws
        -> PlaylistSuggestionsPage
    {
        if mode == .loadFailure { throw PlaylistSuggestError("service_unavailable") }
        let items = order.compactMap { suggestionsByID[$0]?.summary }
            .filter { ($0.dismissed) == (status == .dismissed) }
        let active = jobs.values.first { $0.status.isActive }
        return PlaylistSuggestionsPage(items: items, nextCursor: nil, lastScannedAt: scannedAt, activeJob: active)
    }

    public func suggestion(id: String, channelID: String) throws -> PlaylistSuggestion {
        guard let suggestion = suggestionsByID[id] else { throw PlaylistSuggestError("not_found") }
        return suggestion
    }

    public func dismiss(id: String, channelID: String, revision: String, key: UUID) throws {
        guard let suggestion = suggestionsByID[id] else { throw PlaylistSuggestError("not_found") }
        guard suggestion.summary.revision == revision else { throw PlaylistSuggestError("stale_revision") }
        suggestionsByID[id] = Self.with(suggestion, dismissed: true)
    }

    public func restore(id: String, channelID: String, key: UUID) throws {
        guard let suggestion = suggestionsByID[id] else { throw PlaylistSuggestError("not_found") }
        suggestionsByID[id] = Self.with(suggestion, dismissed: false)
    }

    public func createPlaylist(
        channelID: String, title: LocalizedText, visibility: PlaylistVisibility, videoIDs: [String]
    ) throws -> CreatedPlaylist {
        guard !videoIDs.isEmpty, videoIDs.count <= 1000 else { throw PlaylistSuggestError("invalid_request") }
        let playlist = CreatedPlaylist(id: "fixture-suggested-playlist-\(created.count + 1)", title: title)
        created.append(playlist)
        return playlist
    }

    public func accept(id: String, channelID: String, playlistID: String, key: UUID) throws {
        guard suggestionsByID[id] != nil else { throw PlaylistSuggestError("not_found") }
        suggestionsByID[id] = nil
        order.removeAll { $0 == id }
    }

    public func scan(channelID: String, key: UUID) -> PlaylistSuggestJob {
        if let job = jobs[key.uuidString] { return job }
        let job = PlaylistSuggestJob(id: key.uuidString, status: .queued, processed: 0, errorCode: nil)
        jobs[job.id] = job
        return job
    }

    public nonisolated func updates(for job: PlaylistSuggestJob, channelID: String)
        -> AsyncThrowingStream<PlaylistSuggestJob, Error>
    {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .milliseconds(450))
                    continuation.yield(await self.advance(job.id, to: .running))
                    try await Task.sleep(for: .seconds(2))
                    continuation.yield(await self.advance(job.id, to: nil))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func suggestedVideos(channelID: String, playlistID: String?, seed: [String], limit: Int) throws
        -> [SuggestedVideo]
    {
        if mode == .loadFailure { throw PlaylistSuggestError("service_unavailable") }
        guard mode != .empty, playlistID != nil || !seed.isEmpty else { return [] }
        let series = Self.series(
            prefix: "fiqh", thumb: "fiqh", en: "Fiqh of Purification — Lesson %d", ar: "فقه الطهارة — الدرس %d",
            count: 6)
        let ramadan = Self.ramadan()
        let picks: [SuggestedVideo] =
            [
                SuggestedVideo(video: series[3], reason: .nextInSeries, number: 4),
                SuggestedVideo(video: series[4], reason: .nextInSeries, number: 5),
                SuggestedVideo(video: series[5], reason: .nextInSeries, number: 6),
                SuggestedVideo(video: series[1], reason: .missingInSeries, number: 2),
                SuggestedVideo(video: ramadan[0], reason: .related, number: nil),
                SuggestedVideo(video: ramadan[1], reason: .related, number: nil),
            ]
        return Array(picks.filter { !seed.contains($0.id) }.prefix(limit))
    }

    private func advance(_ id: String, to status: PlaylistSuggestJob.Status?) -> PlaylistSuggestJob {
        let failed = mode == .scanFailure
        let next = status ?? (failed ? .failed : .succeeded)
        let job = PlaylistSuggestJob(
            id: id, status: next, processed: next.isActive ? 120 : 248,
            errorCode: next == .failed ? "scan_failed" : nil)
        jobs[id] = job
        if next == .succeeded { scannedAt = .now }
        return job
    }

    private static func with(_ suggestion: PlaylistSuggestion, dismissed: Bool) -> PlaylistSuggestion {
        let s = suggestion.summary
        return PlaylistSuggestion(
            summary: PlaylistSuggestionSummary(
                id: s.id, revision: UUID().uuidString, kind: s.kind, title: s.title, fallbackTitle: s.fallbackTitle,
                memberCount: s.memberCount, numbers: s.numbers, previews: s.previews, dismissed: dismissed),
            members: suggestion.members, moreCount: suggestion.moreCount)
    }

    /// Creators' Arabic titles carry Arabic-Indic digits: «الدرس ١٢».
    static func arabicDigits(_ value: Int) -> String {
        String(
            String(value).unicodeScalars.map { scalar in
                guard let digit = Int(String(scalar)), let mapped = UnicodeScalar(0x0660 + digit) else {
                    return Character(scalar)
                }
                return Character(mapped)
            })
    }

    private static let thumbs = ["fiqh", "seerah", "tafsir", "ramadan", "kahf", "patience", "qadr", "khutbah"]

    static func series(
        prefix: String, thumb: String?, en: String?, ar: String?, count: Int, decorate: (Int) -> SuggestionMember? = { _ in nil }
    ) -> [SuggestionMember] {
        (1...count).map { n in
            if let custom = decorate(n) { return custom }
            return SuggestionMember(
                id: "\(prefix)-\(n)",
                title: LocalizedText(
                    en: en.map { $0.replacingOccurrences(of: "%d", with: "\(n)") },
                    ar: ar.map { $0.replacingOccurrences(of: "%d", with: arabicDigits(n)) }),
                thumbnailURL: FixtureLibrary.thumbnail(thumb ?? thumbs[(n - 1) % thumbs.count]),
                durationSeconds: Double(900 + n * 97), number: n)
        }
    }

    private static func ramadan() -> [SuggestionMember] {
        let titles = [
            ("Ramadan reminder: charity", "تذكرة رمضان: الصدقة"), ("Ramadan reminder: fasting", "تذكرة رمضان: الصيام"),
            ("Ramadan reminder: the Quran", "تذكرة رمضان: القرآن"), ("Ramadan reminder: family", "تذكرة رمضان: الأسرة"),
            ("Ramadan reminder: the last ten nights", "تذكرة رمضان: العشر الأواخر"),
            ("Ramadan reminder: night prayer", "تذكرة رمضان: قيام الليل"),
            ("Ramadan reminder: after Ramadan", "تذكرة رمضان: بعد رمضان"),
        ]
        return titles.enumerated().map { index, title in
            SuggestionMember(
                id: "ramadan-\(index + 1)", title: LocalizedText(en: title.0, ar: title.1),
                thumbnailURL: FixtureLibrary.thumbnail(index.isMultiple(of: 2) ? "ramadan" : "qadr"),
                durationSeconds: Double(240 + index * 31), number: nil, isShort: index == 3)
        }
    }

    private static func summary(
        _ id: String, _ kind: PlaylistSuggestionKind, _ title: LocalizedText, _ members: [SuggestionMember],
        total: Int? = nil, dismissed: Bool = false
    ) -> PlaylistSuggestion {
        let numbers = members.compactMap(\.number)
        let previews = members.prefix(4).map {
            SuggestionVideoPreview(
                id: $0.id, title: $0.title, thumbnailURL: $0.thumbnailURL, durationSeconds: $0.durationSeconds)
        }
        let memberCount = total ?? members.count
        return PlaylistSuggestion(
            summary: PlaylistSuggestionSummary(
                id: id, revision: UUID().uuidString, kind: kind, title: title,
                fallbackTitle: title.en ?? title.ar ?? "", memberCount: memberCount,
                numbers: kind == .series ? numbers.min().flatMap { low in numbers.max().map { low...$0 } } : nil,
                previews: Array(previews), dismissed: dismissed),
            members: members, moreCount: memberCount - members.count)
    }

    private static func seed() -> [PlaylistSuggestion] {
        let fiqh = series(
            prefix: "fiqh", thumb: nil, en: "Fiqh of Purification — Lesson %d", ar: "فقه الطهارة — الدرس %d", count: 12
        ) { n in
            let base = SuggestionMember(
                id: "fiqh-\(n)",
                title: LocalizedText(en: "Fiqh of Purification — Lesson \(n)", ar: "فقه الطهارة — الدرس \(arabicDigits(n))"),
                thumbnailURL: FixtureLibrary.thumbnail(thumbs[(n - 1) % thumbs.count]),
                durationSeconds: Double(900 + n * 97), number: n)
            switch n {
            case 3:
                return SuggestionMember(
                    id: base.id, title: base.title, thumbnailURL: base.thumbnailURL,
                    durationSeconds: base.durationSeconds, number: n, visibility: .private)
            case 6:
                return SuggestionMember(
                    id: base.id, title: base.title, thumbnailURL: base.thumbnailURL,
                    durationSeconds: base.durationSeconds, number: n, isDraft: true)
            case 9:
                return SuggestionMember(
                    id: base.id, title: base.title, thumbnailURL: base.thumbnailURL,
                    durationSeconds: base.durationSeconds, number: n,
                    scheduledPublishAt: Date.now.addingTimeInterval(3 * 86_400))
            case 11:
                return SuggestionMember(
                    id: base.id, title: base.title, thumbnailURL: base.thumbnailURL,
                    durationSeconds: base.durationSeconds, number: n,
                    playlists: [
                        SuggestionMemberPlaylist(
                            id: "fixture-playlist-1",
                            title: FixtureLibrary.prefersArabic() ? "سلسلة التفسير" : "Tafsir series")
                    ])
            default: return base
            }
        }
        let prophets = series(
            prefix: "prophets", thumb: nil,
            en: "Stories of the Prophets from Adam to Muhammad, peace be upon them — Part %d",
            ar: "قصص الأنبياء من آدم إلى محمد عليهم الصلاة والسلام — الحلقة %d", count: 24)
        let adhkar = (1...5).map { n in
            SuggestionMember(
                id: "adhkar-\(n)",
                title: LocalizedText(
                    ar: "أذكار الصباح والمساء: \(["آية الكرسي", "المعوذات", "سيد الاستغفار", "التسبيح", "الدعاء"][n - 1])"),
                thumbnailURL: FixtureLibrary.thumbnail(n.isMultiple(of: 2) ? "patience" : "qadr"),
                durationSeconds: Double(180 + n * 40), number: nil)
        }
        let khutbahs = (1...4).map { n in
            SuggestionMember(
                id: "khutbah-\(n)",
                title: LocalizedText(en: "Friday khutbah: week \(n)", ar: "خطبة الجمعة: الأسبوع \(arabicDigits(n))"),
                thumbnailURL: FixtureLibrary.thumbnail("khutbah"), durationSeconds: Double(1800 + n * 60), number: nil)
        }
        return [
            summary("fiqh", .series, LocalizedText(en: "Fiqh of Purification", ar: "فقه الطهارة"), fiqh),
            summary(
                "prophets", .series,
                LocalizedText(
                    en: "Stories of the Prophets from Adam to Muhammad, peace be upon them",
                    ar: "قصص الأنبياء من آدم إلى محمد عليهم الصلاة والسلام"), prophets),
            summary("ramadan", .topic, LocalizedText(en: "Ramadan reminder", ar: "تذكرة رمضان"), ramadan()),
            summary("adhkar", .topic, LocalizedText(ar: "أذكار الصباح والمساء"), adhkar),
            summary(
                "khutbah", .topic, LocalizedText(en: "Friday khutbah", ar: "خطبة الجمعة"), khutbahs, dismissed: true),
        ]
    }
}
