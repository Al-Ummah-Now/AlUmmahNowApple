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
    private let fileRemover: @Sendable (String) throws -> Void

    public init(
        rootURL: URL, environment: AppEnvironment = .fromInfoDictionary(Bundle.main.infoDictionary),
        fileRemover: @escaping @Sendable (String) throws -> Void = { try FileManager.default.removeItem(atPath: $0) }
    ) throws {
        // Another brand's manifest, and the videos beside it, are in its own folder under `rootURL`.
        let tenant = try Tenant(environment: environment)
        let manifestURL = URL(fileURLWithPath: try tenant.path(path: rootURL.appendingPathComponent("manifest.json").path))
        let rootURL = manifestURL.deletingLastPathComponent()
        self.rootURL = rootURL
        self.manifestURL = manifestURL
        self.fileRemover = fileRemover
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = rootURL
        try? mutableRoot.setResourceValues(values)
        self.core = try AunCore.OfflineDownloadStore.openForTenant(tenant: tenant, path: manifestURL.path)
        _ = try reconcileOrphanedFilesIfNeeded()
    }

    public func revocationsCursor() throws -> UInt64 {
        try core.revocationsCursor()
    }

    public func hasLocalDownloads() throws -> Bool {
        try core.hasLocalDownloads()
    }

    public func needsDiskReconciliation() throws -> Bool {
        try core.needsDiskReconciliation()
    }

    public func isPlayableOffline(userId: String, videoId: String) throws -> Bool {
        try core.isPlayableOffline(userId: userId, videoId: videoId)
    }

    public func totalBytes() throws -> UInt64 {
        try core.totalBytes()
    }

    /// Lists visible (non-removed) downloads owned by `userID`, newest first.
    public func listForUser(userID: String) throws -> [AunCore.OfflineDownloadItem] {
        let trimmed = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return try core.listForUser(userId: trimmed)
    }

    /// Distinct sorted video IDs for visible (non-removed) downloads owned by `userID`.
    /// Never returns video IDs belonging to other accounts on this device.
    public func videoIDs(forUser userID: String) throws -> [String] {
        Array(Set(try listForUser(userID: userID).map(\.videoId))).sorted()
    }

    /// Records currently in `Removed` status awaiting confirmed file deletion on disk.
    public func pendingDeletions() throws -> [AunCore.OfflineDownloadItem] {
        try core.pendingDeletions()
    }

    public func tryReserve(
        item: AunCore.OfflineDownloadItem,
        settings: AunCore.OfflineDownloadSettings,
        network: AunCore.OfflineNetworkKind,
        availableDiskBytes: UInt64? = nil
    ) throws -> AunCore.OfflineReserveResult {
        try core.tryReserve(
            item: item, settings: settings, network: network, availableDiskBytes: availableDiskBytes)
    }

    public func markCompleted(
        userID: String, videoID: String, reservationID: UInt64, finalBytes: UInt64, nowMs: Int64
    ) throws -> AunCore.OfflineUpdateOutcome {
        try core.markCompleted(
            userId: userID, videoId: videoID, reservationId: reservationID, finalBytes: finalBytes, nowMs: nowMs)
    }

    /// Two-phase delete for a single `(userID, videoID)` record: marks `Removed`, deletes files on disk,
    /// and confirms removal only once every local file is gone.
    @discardableResult
    public func remove(userID: String, videoID: String) throws -> Bool {
        guard let item = try core.remove(userId: userID, videoId: videoID) else { return false }
        guard deleteItemFiles(item) else { return false }
        return try core.confirmRemoved(userId: item.userId, videoId: item.videoId)
    }

    /// Two-phase sign-out cleanup for `userID`: marks every record `Removed`, deletes local files,
    /// and confirms each record whose files were deleted. Failed deletes remain in `pendingDeletions()`.
    @discardableResult
    public func clearForUser(_ userID: String) throws -> Int {
        let toDelete = try core.clearForUser(userId: userID)
        var confirmed: [AunCore.OfflineDownloadKey] = []
        for item in toDelete where deleteItemFiles(item) {
            confirmed.append(AunCore.OfflineDownloadKey(userId: item.userId, videoId: item.videoId))
        }
        if !confirmed.isEmpty {
            _ = try core.confirmRemovedBatch(keys: confirmed)
        }
        return confirmed.count
    }

    /// Retries file deletion for every record currently in `Removed` status and confirms removal
    /// only once its media and thumbnail files are gone from disk.
    @discardableResult
    public func retryPendingDeletions() throws -> Int {
        let pending = try core.pendingDeletions()
        guard !pending.isEmpty else { return 0 }
        var confirmed: [AunCore.OfflineDownloadKey] = []
        for item in pending where deleteItemFiles(item) {
            confirmed.append(AunCore.OfflineDownloadKey(userId: item.userId, videoId: item.videoId))
        }
        if !confirmed.isEmpty {
            _ = try core.confirmRemovedBatch(keys: confirmed)
        }
        return confirmed.count
    }

    /// Retries any unconfirmed pending deletions and reconciles orphaned files on disk against the Rust manifest
    /// (including after corrupt-manifest quarantine). Only calls `markReconciled()` when every orphan file deletion
    /// succeeded so a failed delete stays pending for the next run.
    @discardableResult
    public func reconcileOrphanedFilesIfNeeded() throws -> Int {
        var removed = try retryPendingDeletions()
        guard try core.needsDiskReconciliation() else { return removed }
        let diskPaths = Self.scanRegularFiles(under: rootURL, excluding: manifestURL)
        let orphans = try core.reconcileOrphanedPaths(downloadRoot: rootURL.path, diskPaths: diskPaths)
        var allDeleted = true
        for path in orphans {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            do {
                try fileRemover(path)
                removed += 1
            } catch {
                allDeleted = false
            }
        }
        if allDeleted {
            try core.markReconciled()
        }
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
            if deleteItemFiles(item) {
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
    /// Any item whose file deletion fails remains in `pendingDeletions()` for retry.
    @discardableResult
    public func applyAvailabilitySync(_ decisions: [AvailabilitySyncDecision]) throws -> Int {
        let ffiDecisions = decisions.map {
            AunCore.OfflineAvailabilityResult(videoId: $0.videoId, available: $0.available, reason: $0.reason)
        }
        let toDelete = try core.applyAvailabilitySync(results: ffiDecisions)
        var confirmed: [AunCore.OfflineDownloadKey] = []
        for item in toDelete where deleteItemFiles(item) {
            confirmed.append(AunCore.OfflineDownloadKey(userId: item.userId, videoId: item.videoId))
        }
        if !confirmed.isEmpty {
            _ = try core.confirmRemovedBatch(keys: confirmed)
        }
        return confirmed.count
    }

    /// Runs pending-deletion / orphan cleanup, a revocations pagination loop, and availability sync (E14-D8).
    /// Runs even when `offlineDownloads` feature is off. Availability sync still runs even if revocations throws.
    @discardableResult
    public func syncRevocationsAndAvailability(
        using service: any OfflineDownloadsServicing, videoIDs: [String], maxPages: Int = 20
    ) async throws -> Int {
        try await runSync(using: service, videoIDsProvider: { videoIDs }, maxPages: maxPages)
    }

    /// Runs pending-deletion / orphan cleanup, revocations pagination, and availability sync scoped strictly
    /// to `userID`'s visible downloads (never another account's IDs).
    @discardableResult
    public func syncRevocationsAndAvailability(
        using service: any OfflineDownloadsServicing, forUser userID: String?, maxPages: Int = 20
    ) async throws -> Int {
        try await runSync(
            using: service,
            videoIDsProvider: {
                guard let userID else { return [] }
                return try self.videoIDs(forUser: userID)
            },
            maxPages: maxPages)
    }

    private func runSync(
        using service: any OfflineDownloadsServicing,
        videoIDsProvider: () throws -> [String],
        maxPages: Int
    ) async throws -> Int {
        var totalRemoved = 0
        var firstError: (any Error)?

        do {
            try Task.checkCancellation()
            totalRemoved += try reconcileOrphanedFilesIfNeeded()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            firstError = firstError ?? error
        }

        do {
            var pages = 0
            while pages < maxPages {
                try Task.checkCancellation()
                let cursor = try revocationsCursor()
                let page = try await service.fetchRevocations(since: cursor)
                totalRemoved += try applyRevocations(page.entries, newCursor: page.cursor)
                pages += 1
                if !page.hasMore || page.entries.isEmpty || page.cursor <= cursor {
                    break
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            firstError = firstError ?? error
        }

        do {
            try Task.checkCancellation()
            let videoIDs = try videoIDsProvider()
            if !videoIDs.isEmpty {
                let decisions = try await service.syncAvailability(videoIds: videoIDs)
                totalRemoved += try applyAvailabilitySync(decisions)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            firstError = firstError ?? error
        }

        if let firstError {
            throw firstError
        }
        return totalRemoved
    }

    private func deleteItemFiles(_ item: AunCore.OfflineDownloadItem) -> Bool {
        var ok = true
        let mediaURL = Self.resolveRelativeOrPath(item.localPath, rootURL: rootURL)
        if FileManager.default.fileExists(atPath: mediaURL.path) {
            do { try fileRemover(mediaURL.path) } catch { ok = false }
        }
        if let thumb = item.thumbnailPath, !thumb.isEmpty {
            let thumbURL = Self.resolveRelativeOrPath(thumb, rootURL: rootURL)
            if FileManager.default.fileExists(atPath: thumbURL.path) {
                do { try fileRemover(thumbURL.path) } catch { ok = false }
            }
        }
        return ok
    }

    private static func resolveRelativeOrPath(_ raw: String, rootURL: URL) -> URL {
        raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : rootURL.appendingPathComponent(raw)
    }

    private static func scanRegularFiles(under rootURL: URL, excluding manifestURL: URL) -> [String] {
        // Do NOT pass `.skipsHiddenFiles`: crashed dot-prefixed staging files (e.g. `.tmp.<uuid>.mp4`)
        // must be discovered so orphan reconciliation can purge them.
        guard
            let enumerator = FileManager.default.enumerator(
                at: rootURL, includingPropertiesForKeys: [.isRegularFileKey], options: [])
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
