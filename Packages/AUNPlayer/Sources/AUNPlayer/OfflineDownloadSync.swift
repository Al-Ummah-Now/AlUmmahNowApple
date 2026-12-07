import AUNCoreBridge
import Foundation

/// Coordinates urgent revocations (`GET /api/v1/downloads/revocations`) and hygiene availability sync
/// (`POST /api/v1/downloads/sync`) against `OfflineDownloadStore` (E14-D8).
/// Always runs when signed in — even if `offlineDownloads` feature is off — so revoked/deleted media purges promptly.
public actor OfflineDownloadSyncCoordinator {
    private let service: any OfflineDownloadsServicing
    private let store: OfflineDownloadStore

    public struct SyncSummary: Equatable, Sendable {
        public var revokedRemoved: Int
        public var syncRemoved: Int
        public var finalCursor: UInt64

        public init(revokedRemoved: Int = 0, syncRemoved: Int = 0, finalCursor: UInt64 = 0) {
            self.revokedRemoved = revokedRemoved
            self.syncRemoved = syncRemoved
            self.finalCursor = finalCursor
        }
    }

    public init(service: any OfflineDownloadsServicing, store: OfflineDownloadStore) {
        self.service = service
        self.store = store
    }

    /// Runs revocations pagination + availability sync in one pass.
    /// Availability sync still runs even if revocations throws so hygiene cleanup is not blocked.
    @discardableResult
    public func runRevocationsAndSync(forUser userId: String? = nil, maxPages: Int = 20) async throws -> SyncSummary {
        _ = await store.retryPendingRemovals()
        var revokedTotal = 0
        var firstError: (any Error)?

        do {
            var pages = 0
            while pages < maxPages {
                try Task.checkCancellation()
                let cursor = await store.revocationsCursor
                let page = try await service.fetchRevocations(since: cursor)
                revokedTotal += try await store.applyRevocations(page.entries, newCursor: page.cursor)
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

        var syncRemoved = 0
        do {
            try Task.checkCancellation()
            let videoIDs: [String] =
                if let userId {
                    Array(Set(await store.allDownloads(userId: userId).map(\.videoId))).sorted()
                } else {
                    await store.allVideoIDsForSync()
                }
            if !videoIDs.isEmpty {
                let decisions = try await service.syncAvailability(videoIds: videoIDs)
                syncRemoved = try await store.applyAvailabilitySync(decisions)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            firstError = firstError ?? error
        }

        if let firstError {
            throw firstError
        }
        return SyncSummary(
            revokedRemoved: revokedTotal, syncRemoved: syncRemoved, finalCursor: await store.revocationsCursor)
    }
}
