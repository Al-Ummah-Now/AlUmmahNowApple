import AUNCoreBridge
import AunCore
import Foundation

/// Swift adapter over Rust `aun-downloads` (`AlUmmahNowCore#53` / `AunCore.OfflineDownloadStore`),
/// ensuring Apple shares the exact same manifest format, two-phase non-revivable deletion,
/// revocations cursor, quarantine salvage, and orphan reconciliation as Android and Desktop.
public final class CoreOfflineDownloadStore: @unchecked Sendable {
    public let rootURL: URL
    public let manifestURL: URL
    private let core: AunCore.OfflineDownloadStore

    public init(rootURL: URL) throws {
        self.rootURL = rootURL
        self.manifestURL = rootURL.appendingPathComponent("manifest.json")
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = rootURL
        try? mutableRoot.setResourceValues(values)
        self.core = try AunCore.OfflineDownloadStore.open(path: manifestURL.path)
        try reconcileOrphanedFilesIfNeeded()
    }

    public func revocationsCursor() throws -> UInt64 {
        try core.revocationsCursor()
    }

    public func hasLocalDownloads() throws -> Bool {
        try core.hasLocalDownloads()
    }

    public func isPlayableOffline(userId: String, videoId: String) throws -> Bool {
        try core.isPlayableOffline(userId: userId, videoId: videoId)
    }

    public func totalBytes() throws -> UInt64 {
        try core.totalBytes()
    }

    /// Reconciles any orphaned files on disk against the Rust manifest (including after corrupt-manifest quarantine)
    /// and deletes unlisted files so revoked media can never survive on disk.
    @discardableResult
    public func reconcileOrphanedFilesIfNeeded() throws -> Int {
        guard try core.needsDiskReconciliation() else { return 0 }
        let diskPaths = Self.scanRegularFiles(under: rootURL, excluding: manifestURL)
        let orphans = try core.reconcileOrphanedPaths(downloadRoot: rootURL.path, diskPaths: diskPaths)
        var removed = 0
        for path in orphans where (try? FileManager.default.removeItem(atPath: path)) != nil {
            removed += 1
        }
        try core.markReconciled()
        return removed
    }

    /// Applies revocations from `GET /api/v1/downloads/revocations?since=<seq>`, deletes files on disk,
    /// confirms removal in Rust `aun-downloads`, and advances the cursor only once every revoked file is gone.
    @discardableResult
    public func applyRevocations(
        _ entries: [DownloadRevocationEntry], newCursor: UInt64
    ) throws -> Int {
        let ffiEntries = entries.map { AunCore.OfflineRevocationEntry(seq: $0.seq, videoId: $0.videoId) }
        let toDelete = try core.applyRevocations(entries: ffiEntries)
        var allDeleted = true
        var confirmed: [AunCore.OfflineDownloadKey] = []
        for item in toDelete {
            if Self.deleteItemFiles(item, rootURL: rootURL) {
                confirmed.append(AunCore.OfflineDownloadKey(userId: item.userId, videoId: item.videoId))
            } else {
                allDeleted = false
            }
        }
        if !confirmed.isEmpty {
            _ = try core.confirmRemovedBatch(keys: confirmed)
        }
        if allDeleted, newCursor > (try core.revocationsCursor()) {
            try core.commitRevocationsCursor(newSeq: newCursor)
        }
        return confirmed.count
    }

    /// Applies availability sync decisions from `POST /api/v1/downloads/sync` and deletes unavailable files.
    @discardableResult
    public func applyAvailabilitySync(_ decisions: [AvailabilitySyncDecision]) throws -> Int {
        let ffiDecisions = decisions.map {
            AunCore.OfflineAvailabilityResult(videoId: $0.videoId, available: $0.available, reason: $0.reason)
        }
        let toDelete = try core.applyAvailabilitySync(results: ffiDecisions)
        var confirmed: [AunCore.OfflineDownloadKey] = []
        for item in toDelete where Self.deleteItemFiles(item, rootURL: rootURL) {
            confirmed.append(AunCore.OfflineDownloadKey(userId: item.userId, videoId: item.videoId))
        }
        if !confirmed.isEmpty {
            _ = try core.confirmRemovedBatch(keys: confirmed)
        }
        return confirmed.count
    }

    /// Runs a full revocations pagination loop + availability sync against `service` (E14-D8).
    /// Runs even when `offlineDownloads` feature is off.
    @discardableResult
    public func syncRevocationsAndAvailability(
        using service: any OfflineDownloadsServicing, videoIDs: [String], maxPages: Int = 20
    ) async throws -> Int {
        var totalRemoved = 0
        var pages = 0
        while pages < maxPages {
            let cursor = try revocationsCursor()
            let page = try await service.fetchRevocations(since: cursor)
            totalRemoved += try applyRevocations(page.entries, newCursor: page.cursor)
            pages += 1
            if !page.hasMore || page.entries.isEmpty || page.cursor <= cursor {
                break
            }
        }
        if !videoIDs.isEmpty {
            let decisions = try await service.syncAvailability(videoIds: videoIDs)
            totalRemoved += try applyAvailabilitySync(decisions)
        }
        return totalRemoved
    }

    private static func deleteItemFiles(_ item: AunCore.OfflineDownloadItem, rootURL: URL) -> Bool {
        var ok = true
        let mediaURL = resolveRelativeOrPath(item.localPath, rootURL: rootURL)
        if FileManager.default.fileExists(atPath: mediaURL.path) {
            if (try? FileManager.default.removeItem(at: mediaURL)) == nil { ok = false }
        }
        if let thumb = item.thumbnailPath, !thumb.isEmpty {
            let thumbURL = resolveRelativeOrPath(thumb, rootURL: rootURL)
            if FileManager.default.fileExists(atPath: thumbURL.path) {
                if (try? FileManager.default.removeItem(at: thumbURL)) == nil { ok = false }
            }
        }
        return ok
    }

    private static func resolveRelativeOrPath(_ raw: String, rootURL: URL) -> URL {
        raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : rootURL.appendingPathComponent(raw)
    }

    private static func scanRegularFiles(under rootURL: URL, excluding manifestURL: URL) -> [String] {
        guard
            let enumerator = FileManager.default.enumerator(
                at: rootURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        else { return [] }
        let manifestPath = manifestURL.standardizedFileURL.path
        var results: [String] = []
        for case let fileURL as URL in enumerator {
            let isFile = (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            let path = fileURL.standardizedFileURL.path
            if isFile && path != manifestPath && !path.hasSuffix(".lock") {
                results.append(path)
            }
        }
        return results
    }
}
