import AUNCoreBridge
import AunCore
import Foundation

/// Suggested playlists and suggested videos through the typed Core API (wiki AUN-PLAYLIST-SUGGEST).
struct CorePlaylistSuggestService: PlaylistSuggestServicing {
    let makeClient: @Sendable () async throws -> ApiClient

    func enabled(channelID: String?) async throws -> Bool? {
        try await request { try await $0.playlistSuggestionsEnabled(channelId: channelID) }
    }

    func suggestions(
        channelID: String, status: AUNCoreBridge.PlaylistSuggestionStatus, cursor: String?
    ) async throws
        -> AUNCoreBridge.PlaylistSuggestionsPage
    {
        try await request { client in
            let page = try await client.playlistSuggestions(
                query: PlaylistSuggestionsQuery(
                    channelId: channelID, status: status == .open ? .open : .dismissed, cursor: cursor,
                    limit: nil))
            return AUNCoreBridge.PlaylistSuggestionsPage(
                items: page.items.compactMap(Self.summary), nextCursor: page.nextCursor,
                lastScannedAt: Self.date(page.lastScannedAt), activeJob: page.activeJob.map(Self.job))
        }
    }

    func suggestion(id: String, channelID: String) async throws -> AUNCoreBridge.PlaylistSuggestion {
        try await request { client in
            let item = try await client.playlistSuggestion(id: id, channelId: channelID)
            guard let summary = Self.summary(item) else {
                throw PlaylistSuggestError("service_unavailable")
            }
            return AUNCoreBridge.PlaylistSuggestion(
                summary: summary, members: item.members.map(Self.member),
                moreCount: Int(clamping: item.moreCount))
        }
    }

    func dismiss(id: String, channelID: String, revision: String, key: UUID) async throws {
        _ = try await request {
            try await $0.playlistSuggestionDismiss(
                id: id, channelId: channelID, revision: revision, key: key.uuidString)
        }
    }

    func restore(id: String, channelID: String, key: UUID) async throws {
        _ = try await request {
            try await $0.playlistSuggestionRestore(id: id, channelId: channelID, key: key.uuidString)
        }
    }

    func createPlaylist(
        channelID: String, title: LocalizedText, visibility: PlaylistVisibility, videoIDs: [String]
    ) async throws -> CreatedPlaylist {
        var names: [String: String] = [:]
        names["en"] = title.en
        names["ar"] = title.ar
        let metadata = PlaylistMetadata(
            title: title.en ?? title.ar, titleLocalized: names, visibility: Self.visibility(visibility))
        return try await request { client in
            let playlist = try await client.playlistCreateWithVideos(
                channelId: channelID, metadata: metadata, videoIds: videoIDs)
            return CreatedPlaylist(
                id: playlist.id,
                title: LocalizedText(
                    en: playlist.titleLocalized?["en"] ?? title.en,
                    ar: playlist.titleLocalized?["ar"] ?? title.ar))
        }
    }

    func accept(id: String, channelID: String, playlistID: String, key: UUID) async throws {
        _ = try await request {
            try await $0.playlistSuggestionAccept(
                id: id, channelId: channelID, playlistId: playlistID, key: key.uuidString)
        }
    }

    func scan(channelID: String, key: UUID) async throws -> AUNCoreBridge.PlaylistSuggestJob {
        try await request {
            Self.job(try await $0.playlistSuggestScan(channelId: channelID, key: key.uuidString))
        }
    }

    func updates(for job: AUNCoreBridge.PlaylistSuggestJob, channelID: String)
        -> AsyncThrowingStream<AUNCoreBridge.PlaylistSuggestJob, Error>
    {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await request { client in
                        let snapshot = try await client.playlistSuggestJob(jobId: job.id, channelId: channelID)
                        continuation.yield(Self.job(snapshot))
                        if playlistSuggestJobIsActive(status: snapshot.status) {
                            let terminal = try await client.playlistSuggestPollJob(
                                job: snapshot, channelId: channelID)
                            continuation.yield(Self.job(terminal))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func suggestedVideos(channelID: String, playlistID: String?, seed: [String], limit: Int)
        async throws
        -> [AUNCoreBridge.SuggestedVideo]
    {
        try await request { client in
            let page = try await client.suggestedVideos(
                query: SuggestedVideosQuery(
                    channelId: channelID, playlistId: playlistID, seed: seed, limit: UInt32(clamping: limit)))
            return page.items.compactMap { item in
                guard let reason = Self.reason(item.reason) else { return nil }
                return AUNCoreBridge.SuggestedVideo(
                    video: Self.member(item.video), reason: reason,
                    number: item.number.map { Int(clamping: $0) })
            }
        }
    }

    private func request<Value>(_ operation: (ApiClient) async throws -> Value) async throws -> Value {
        do {
            return try await operation(makeClient())
        } catch let error as AunError {
            switch error {
            case .Api(_, let body): throw PlaylistSuggestError(body.code)
            case .Unauthorized: throw PlaylistSuggestError("authentication_required")
            case .Forbidden: throw PlaylistSuggestError("forbidden")
            case .NotFound: throw PlaylistSuggestError("not_found")
            case .Conflict: throw PlaylistSuggestError("stale_revision")
            case .RateLimited: throw PlaylistSuggestError("rate_limited")
            case .Cancelled: throw CancellationError()
            default: throw PlaylistSuggestError("service_unavailable")
            }
        }
    }
}

extension CorePlaylistSuggestService {
    fileprivate static func summary(_ item: AunCore.PlaylistSuggestionSummary) -> AUNCoreBridge
        .PlaylistSuggestionSummary?
    {
        summary(
            id: item.id, revision: item.revision, kind: item.kind, title: item.title, en: item.titleEn,
            ar: item.titleAr, count: item.memberCount, numbers: item.numbers, previews: item.previews,
            dismissed: item.dismissed)
    }

    fileprivate static func summary(_ item: AunCore.PlaylistSuggestion) -> AUNCoreBridge
        .PlaylistSuggestionSummary?
    {
        summary(
            id: item.id, revision: item.revision, kind: item.kind, title: item.title, en: item.titleEn,
            ar: item.titleAr, count: item.memberCount, numbers: item.numbers, previews: item.previews,
            dismissed: item.dismissed)
    }

    // swiftlint:disable:next function_parameter_count
    private static func summary(
        id: String, revision: String, kind: AunCore.PlaylistSuggestionKind, title: String, en: String?,
        ar: String?,
        count: UInt64, numbers: PlaylistSuggestionNumbers?, previews: [PlaylistSuggestVideoPreview],
        dismissed: Bool
    ) -> AUNCoreBridge.PlaylistSuggestionSummary? {
        let mapped: AUNCoreBridge.PlaylistSuggestionKind
        switch kind {
        case .series: mapped = .series
        case .topic: mapped = .topic
        case .unknown: return nil
        }
        let range = numbers.flatMap { numbers -> ClosedRange<Int>? in
            let first = Int(clamping: numbers.first)
            let last = Int(clamping: numbers.last)
            return first <= last ? first...last : nil
        }
        return AUNCoreBridge.PlaylistSuggestionSummary(
            id: id, revision: revision, kind: mapped, title: LocalizedText(en: en, ar: ar),
            fallbackTitle: title,
            memberCount: Int(clamping: count), numbers: range,
            previews: previews.map {
                SuggestionVideoPreview(
                    id: $0.id, title: localized($0.title, en: $0.titleEn, ar: $0.titleAr),
                    thumbnailURL: $0.thumbnailUrl.flatMap(URL.init(string:)),
                    durationSeconds: $0.durationSeconds)
            }, dismissed: dismissed)
    }

    fileprivate static func member(_ item: PlaylistSuggestionMember) -> SuggestionMember {
        SuggestionMember(
            id: item.id, title: localized(item.title, en: item.titleEn, ar: item.titleAr),
            thumbnailURL: item.thumbnailUrl.flatMap(URL.init(string:)),
            durationSeconds: item.durationSeconds,
            number: item.number.map { Int(clamping: $0) }, isShort: item.isShort,
            visibility: visibility(item.visibility), isDraft: item.isDraft,
            scheduledPublishAt: date(item.scheduledPublishAt),
            playlists: item.playlists.map { SuggestionMemberPlaylist(id: $0.id, title: $0.title) })
    }

    fileprivate static func localized(_ fallback: String, en: String?, ar: String?) -> LocalizedText {
        let hasArabic = fallback.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        return LocalizedText(
            en: en ?? (hasArabic ? nil : fallback), ar: ar ?? (hasArabic ? fallback : nil))
    }

    fileprivate static func visibility(_ value: PlaylistSuggestVisibility) -> PlaylistVisibility {
        switch value {
        case .public: .public
        case .unlisted: .unlisted
        case .private, .unknown: .private
        }
    }

    fileprivate static func visibility(_ value: PlaylistVisibility) -> Visibility {
        switch value {
        case .public: .public
        case .unlisted: .unlisted
        case .private: .private
        }
    }

    fileprivate static func reason(_ value: AunCore.SuggestedVideoReason) -> AUNCoreBridge
        .SuggestedVideoReason?
    {
        switch value {
        case .nextInSeries: .nextInSeries
        case .missingInSeries: .missingInSeries
        case .related: .related
        case .unknown: nil
        }
    }

    fileprivate static func job(_ item: AunCore.PlaylistSuggestJob)
        -> AUNCoreBridge.PlaylistSuggestJob
    {
        let status: AUNCoreBridge.PlaylistSuggestJob.Status =
            switch item.status {
            case .queued: .queued
            case .running: .running
            case .retrying: .retrying
            case .succeeded: .succeeded
            case .failed: .failed
            case .cancelled, .unknown: .cancelled
            }
        return AUNCoreBridge.PlaylistSuggestJob(
            id: item.id, status: status, processed: Int(clamping: item.processed),
            errorCode: item.error?.code)
    }

    fileprivate static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }
}
