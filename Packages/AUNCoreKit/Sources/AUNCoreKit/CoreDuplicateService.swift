import AUNCoreBridge
import AunCore
import Foundation

/// Duplicate management through the typed Core API and its shared job poller.
struct CoreDuplicateService: DuplicateServicing, ViewerDuplicateLibraryServicing {
    let makeClient: @Sendable () async throws -> ApiClient

    func studioEnabled(channelID: String?) async throws -> Bool? {
        try await request { try await $0.duplicateFeatures(channelId: channelID).studioDuplicates }
    }

    func collections() async throws -> [DuplicateLibraryCollection] {
        try await request { client in
            guard try await client.duplicateFeatures(channelId: nil).duplicates else { return [] }
            var collections = [DuplicateLibraryCollection(id: .watchLater, title: nil)]
            var cursor: String?
            repeat {
                let page = try await client.playlistsList(query: PlaylistQuery(cursor: cursor, mine: true))
                collections += page.data.filter { $0.channelId.isEmpty }.map { playlist in
                    DuplicateLibraryCollection(
                        id: .personal(playlist.id),
                        title: Self.localized(
                            playlist.title, en: playlist.titleLocalized?["en"], ar: playlist.titleLocalized?["ar"]
                        ))
                }
                cursor = page.cursor.isEmpty ? nil : page.cursor
            } while cursor != nil
            return collections
        }
    }

    func groups(channelID: String?, confidence: DuplicateConfidence?, cursor: String?) async throws
        -> DuplicateGroups
    {
        try await request { client in
            let page = try await client.duplicateGroups(
                query: DuplicateGroupsQuery(
                    channelId: channelID, confidence: confidence.map(Self.confidence), cursor: cursor,
                    limit: nil))
            return DuplicateGroups(
                items: page.items.compactMap(Self.summary), nextCursor: page.nextCursor,
                lastScannedAt: Self.date(page.lastScannedAt), activeJobs: try page.activeJobs.map(Self.job),
                canBulkRemove: page.canBulkRemove)
        }
    }

    func group(id: String) async throws -> DuplicateGroup {
        try await request { try Self.group(try await $0.duplicateGroup(groupId: id)) }
    }

    func keep(id: String, revision: String, keeperID: String?, key: UUID) async throws
        -> DuplicateGroup
    {
        try await request {
            try Self.group(
                try await $0.duplicateKeep(
                    groupId: id, revision: revision, keeperId: keeperID, key: key.uuidString))
        }
    }

    func dismiss(id: String, revision: String, key: UUID) async throws {
        _ = try await request {
            try await $0.duplicateDismiss(groupId: id, revision: revision, key: key.uuidString)
        }
    }

    func remove(id: String, revision: String, keeperID: String, removeIDs: [String], key: UUID)
        async throws -> AUNCoreBridge.DuplicateJob
    {
        try await request {
            try Self.job(
                try await $0.duplicateRemove(
                    groupId: id, revision: revision, keeperId: keeperID, removeIds: removeIDs,
                    key: key.uuidString))
        }
    }

    func preview(channelID: String?, key: UUID) async throws -> DuplicatePreview {
        try await request {
            let preview = try await $0.duplicateBulkPreview(channelId: channelID, key: key.uuidString)
            return DuplicatePreview(
                id: preview.previewId, groupCount: Int(clamping: preview.groupCount),
                videoCount: Int(clamping: preview.videoCount), expiresAt: Self.date(preview.expiresAt))
        }
    }

    func bulkRemove(previewID: String, key: UUID) async throws -> AUNCoreBridge.DuplicateJob {
        try await request {
            try Self.job(try await $0.duplicateBulkRemove(previewId: previewID, key: key.uuidString))
        }
    }

    func scan(channelID: String?, key: UUID) async throws -> AUNCoreBridge.DuplicateJob {
        try await request {
            try Self.job(try await $0.duplicateScan(channelId: channelID, key: key.uuidString))
        }
    }

    func trash(channelID: String?, cursor: String?) async throws -> DuplicateTrash {
        try await request {
            let page = try await $0.duplicateTrash(
                channelId: channelID, query: DuplicatePageQuery(cursor: cursor, limit: nil))
            let items = page.items.compactMap { item -> DuplicateTrashItem? in
                guard let removed = Self.date(item.removedAt),
                    let restorable = Self.date(item.restorableUntil)
                else { return nil }
                return DuplicateTrashItem(
                    video: Self.video(item.video), removedAt: removed, restorableUntil: restorable,
                    canRestore: item.canRestore)
            }
            return DuplicateTrash(
                items: items, nextCursor: page.nextCursor, activeJobs: try page.activeJobs.map(Self.job))
        }
    }

    func restore(videoID: String, key: UUID) async throws -> AUNCoreBridge.DuplicateJob {
        try await request {
            try Self.job(try await $0.duplicateRestore(videoId: videoID, key: key.uuidString))
        }
    }

    func entries(collection: DuplicateCollection, cursor: String?) async throws -> DuplicatePlaylist {
        let (type, id) = Self.collection(collection)
        return try await request {
            let page = try await $0.duplicatePlaylistEntries(
                collectionType: type, collectionId: id,
                query: DuplicatePageQuery(cursor: cursor, limit: nil))
            let items = page.items.map { group in
                DuplicateEntries(
                    videoID: group.videoId,
                    video: group.available ? group.video.map { Self.preview($0) } : nil,
                    suggestedKeeperEntryID: group.suggestedKeeperEntryId,
                    entries: group.entries.map { entry in
                        DuplicateEntry(
                            id: entry.id, position: Int(clamping: entry.position),
                            addedAt: Self.date(entry.addedAt))
                    })
            }
            return DuplicatePlaylist(
                items: items, revision: page.revision, nextCursor: page.nextCursor,
                activeJobs: try page.activeJobs.map(Self.job))
        }
    }

    func removeEntries(
        collection: DuplicateCollection, revision: String, groups: [DuplicateEntryRemoval], key: UUID
    ) async throws -> AUNCoreBridge.DuplicateJob {
        let (type, id) = Self.collection(collection)
        let selections = groups.map {
            PlaylistRemoval(
                videoId: $0.videoID, keeperEntryId: $0.keeperEntryID, removeEntryIds: $0.removeEntryIDs)
        }
        return try await request {
            try Self.job(
                try await $0.duplicatePlaylistRemove(
                    collectionType: type, collectionId: id, revision: revision, groups: selections,
                    key: key.uuidString))
        }
    }

    func job(id: String) async throws -> AUNCoreBridge.DuplicateJob {
        try await request { try Self.job(try await $0.duplicateJob(jobId: id)) }
    }

    func updates(for job: AUNCoreBridge.DuplicateJob) -> AsyncThrowingStream<
        AUNCoreBridge.DuplicateJob, Error
    > {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await request { client in
                        let snapshot = try await client.duplicateJob(jobId: job.id)
                        let current = try Self.job(snapshot)
                        continuation.yield(current)
                        if current.status.isActive {
                            let terminal = try await client.duplicatePollJob(job: snapshot)
                            continuation.yield(try Self.job(terminal))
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

    private func request<Value>(_ operation: (ApiClient) async throws -> Value) async throws -> Value {
        do {
            return try await operation(makeClient())
        } catch let error as AunError {
            switch error {
            case .Api(_, let body): throw DuplicateError(body.code, jobID: body.jobId)
            case .Unauthorized: throw DuplicateError("authentication_required")
            case .Forbidden: throw DuplicateError("forbidden")
            case .NotFound: throw DuplicateError("not_found")
            case .RateLimited: throw DuplicateError("rate_limited")
            case .Cancelled: throw CancellationError()
            default: throw DuplicateError("service_unavailable")
            }
        }
    }
}

extension CoreDuplicateService {
    fileprivate static func summary(_ item: GroupSummary) -> DuplicateGroup? {
        guard let confidence = confidence(item.confidence) else { return nil }
        return DuplicateGroup(
            id: item.id, revision: item.revision, confidence: confidence,
            suggestedKeeperID: item.suggestedKeeperId,
            pinnedKeeperID: item.pinnedKeeperId,
            members: [preview(item.keeper, channel: item.channels.first)],
            canRemove: item.canRemove, crossChannel: item.crossChannel)
    }

    fileprivate static func group(_ item: Group) throws -> DuplicateGroup {
        guard let confidence = confidence(item.confidence) else {
            throw DuplicateError("service_unavailable")
        }
        return DuplicateGroup(
            id: item.id, revision: item.revision, confidence: confidence,
            suggestedKeeperID: item.suggestedKeeperId,
            pinnedKeeperID: item.pinnedKeeperId, members: item.members.map(video),
            canRemove: item.canRemove, crossChannel: item.crossChannel)
    }

    fileprivate static func preview(_ item: VideoPreview, channel: GroupChannel? = nil)
        -> DuplicateVideo
    {
        DuplicateVideo(
            id: item.id, title: localized(item.title, en: item.titleEn, ar: item.titleAr),
            thumbnailURL: item.thumbnailUrl.flatMap(URL.init(string:)),
            channel: channel.map { localized($0.name, en: $0.nameEn, ar: $0.nameAr) } ?? LocalizedText(),
            durationSeconds: item.durationSeconds.flatMap(seconds), views: 0, canRemove: false)
    }

    fileprivate static func video(_ item: VideoSummary) -> DuplicateVideo {
        DuplicateVideo(
            id: item.id, title: localized(item.title, en: item.titleEn, ar: item.titleAr),
            thumbnailURL: item.thumbnailUrl.flatMap(URL.init(string:)),
            channel: localized(item.channelName, en: item.channelNameEn, ar: item.channelNameAr),
            durationSeconds: item.durationSeconds.flatMap(seconds), views: Int(clamping: item.views),
            canRemove: item.canRemove, sizeBytes: item.sizeBytes.map { Int64(clamping: $0) },
            uploadedAt: date(item.uploadedAt),
            captionLanguages: item.captionLanguages,
            playlists: item.playlists.map { localized($0.title, en: $0.titleEn, ar: $0.titleAr) })
    }

    fileprivate static func localized(_ fallback: String, en: String?, ar: String?) -> LocalizedText {
        let hasArabic = fallback.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        return LocalizedText(
            en: en ?? (hasArabic ? nil : fallback), ar: ar ?? (hasArabic ? fallback : nil))
    }

    fileprivate static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    fileprivate static func seconds(_ value: Double) -> Int? { Int(exactly: value.rounded()) }

    fileprivate static func collection(_ collection: DuplicateCollection) -> (CollectionType, String) {
        switch collection {
        case .channel(let id): (.channel, id)
        case .personal(let id): (.personal, id)
        case .watchLater: (.watchLater, "me")
        }
    }

    fileprivate static func confidence(_ value: DuplicateConfidence) -> Confidence {
        switch value {
        case .exact: .exact
        case .likely: .likely
        case .possible: .possible
        }
    }

    fileprivate static func confidence(_ value: Confidence) -> DuplicateConfidence? {
        switch value {
        case .exact: .exact
        case .likely: .likely
        case .possible: .possible
        case .unknown: nil
        }
    }

    fileprivate static func job(_ item: AunCore.DuplicateJob) throws -> AUNCoreBridge.DuplicateJob {
        guard let kind = AUNCoreBridge.DuplicateJob.Kind(rawValue: String(describing: item.kind)),
            let status = AUNCoreBridge.DuplicateJob.Status(rawValue: String(describing: item.status))
        else { throw DuplicateError("service_unavailable") }
        return AUNCoreBridge.DuplicateJob(
            id: item.id, kind: kind, status: status, processed: Int(clamping: item.processed),
            total: item.total.map { Int(clamping: $0) }, errorCode: item.error?.code)
    }
}

final class CoreViewerDuplicateToken: TokenSource {
    private let token: String

    init(token: String) { self.token = token }

    func accessToken() -> String? { token }
    func refresh() throws -> String? { nil }
}

extension CoreDuplicateService {
    static func configuration(environment: AppEnvironment, userAgent: String) -> ApiClientConfig {
        let language = UserDefaults.standard.string(forKey: "AUNLanguage").flatMap(AppLanguage.init(rawValue:)) ?? .en
        return ApiClientConfig(
            baseUrl: environment.apiBaseURL.absoluteString, userAgent: userAgent, locale: language.rawValue,
            timeoutMs: 15000, maxAttempts: 3, client: AUNClient.value)
    }
}

/// Installs the typed Core duplicate client without replacing the viewer's authentication session.
public enum CoreViewerDuplicateBootstrap {
    public static func install(in bridge: CoreBridge, fixtures: Bool) -> CoreBridge {
        guard !fixtures else { return bridge }
        let auth = bridge.auth
        let environment = bridge.environment
        let duplicateService = CoreDuplicateService {
            guard let token = try await auth.accessToken(), !token.isEmpty else {
                throw DuplicateError("authentication_required")
            }
            let configuration = CoreDuplicateService.configuration(
                environment: environment, userAgent: "\(AppBrand.current.token)-Viewer-Apple")
            return try ApiClient.forTenant(
                tenant: Tenant(environment: environment), config: configuration,
                tokens: CoreViewerDuplicateToken(token: token))
        }
        var connected = bridge
        connected.duplicates = duplicateService
        connected.duplicateLibrary = duplicateService
        return connected
    }
}
