import Foundation

public enum DuplicateConfidence: String, CaseIterable, Sendable {
    case exact, likely, possible
}

public struct DuplicateVideo: Identifiable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let thumbnailURL: URL?
    public let arabicThumbnailURL: URL?
    public let channel: LocalizedText
    public let durationSeconds: Int?
    public let views: Int
    public let canRemove: Bool
}

public struct DuplicateGroup: Identifiable, Sendable {
    public let id: String
    public var revision: String
    public let confidence: DuplicateConfidence
    public let suggestedKeeperID: String
    public var pinnedKeeperID: String?
    public var members: [DuplicateVideo]
    public let canRemove: Bool
    public var keeperID: String { pinnedKeeperID ?? suggestedKeeperID }
}

public struct DuplicateGroups: Sendable {
    public let items: [DuplicateGroup]
    public let nextCursor: String?
    public let lastScannedAt: Date?
    public let activeJobs: [DuplicateJob]
    public let canBulkRemove: Bool
}

public struct DuplicateTrashItem: Identifiable, Sendable {
    public let video: DuplicateVideo
    public let removedAt: Date
    public let restorableUntil: Date
    public let canRestore: Bool
    public var id: String { video.id }
}

public struct DuplicateTrash: Sendable {
    public let items: [DuplicateTrashItem]
    public let nextCursor: String?
    public let activeJobs: [DuplicateJob]
}

public struct DuplicatePreview: Sendable {
    public let id: String?
    public let groupCount: Int
    public let videoCount: Int
    public let expiresAt: Date?
}

public enum DuplicateCollection: Hashable, Sendable {
    case channel(String), personal(String), watchLater
}

public struct DuplicateEntry: Identifiable, Sendable {
    public let id: String
    public let position: Int
    public let addedAt: Date?
}

public struct DuplicateEntries: Identifiable, Sendable {
    public let videoID: String
    public let video: DuplicateVideo?
    public let suggestedKeeperEntryID: String
    public let entries: [DuplicateEntry]
    public var id: String { videoID }
}

public struct DuplicatePlaylist: Sendable {
    public let items: [DuplicateEntries]
    public let revision: String
    public let nextCursor: String?
    public let activeJobs: [DuplicateJob]
}

public struct DuplicateEntryRemoval: Sendable {
    public let videoID: String
    public let keeperEntryID: String
    public let removeEntryIDs: [String]

    public init(videoID: String, keeperEntryID: String, removeEntryIDs: [String]) {
        self.videoID = videoID
        self.keeperEntryID = keeperEntryID
        self.removeEntryIDs = removeEntryIDs
    }
}

public struct DuplicateJob: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case scan, remove, bulkRemove, playlistRemove, restore
    }

    public enum Status: String, Sendable {
        case queued, running, retrying, succeeded, failed, cancelled

        public var isActive: Bool { self == .queued || self == .running || self == .retrying }
    }

    public let id: String
    public let kind: Kind
    public let status: Status
    public let processed: Int
    public let total: Int?
    public let errorCode: String?
}

public struct DuplicateError: Error, Sendable {
    public let code: String
    public let jobID: String?

    public init(_ code: String, jobID: String? = nil) {
        self.code = code
        self.jobID = jobID
    }
}

/// Scoped to the signed-in account by the bridge factory. The polling stream comes from the same bridge as the jobs.
public protocol DuplicateServicing: Sendable {
    func groups(channelID: String?, confidence: DuplicateConfidence?, cursor: String?) async throws -> DuplicateGroups
    func group(id: String) async throws -> DuplicateGroup
    func keep(id: String, revision: String, keeperID: String?, key: UUID) async throws -> DuplicateGroup
    func dismiss(id: String, revision: String, key: UUID) async throws
    func remove(id: String, revision: String, keeperID: String, removeIDs: [String], key: UUID) async throws -> DuplicateJob
    func preview(channelID: String?, key: UUID) async throws -> DuplicatePreview
    func bulkRemove(previewID: String, key: UUID) async throws -> DuplicateJob
    func scan(channelID: String?, key: UUID) async throws -> DuplicateJob
    func trash(channelID: String?, cursor: String?) async throws -> DuplicateTrash
    func restore(videoID: String, key: UUID) async throws -> DuplicateJob
    func entries(collection: DuplicateCollection, cursor: String?) async throws -> DuplicatePlaylist
    func removeEntries(
        collection: DuplicateCollection, revision: String, groups: [DuplicateEntryRemoval], key: UUID
    ) async throws -> DuplicateJob
    func job(id: String) async throws -> DuplicateJob
    func updates(for job: DuplicateJob) -> AsyncThrowingStream<DuplicateJob, Error>
}

public struct DuplicateLibraryCollection: Identifiable, Sendable {
    public let id: DuplicateCollection
    public let title: LocalizedText?
}
