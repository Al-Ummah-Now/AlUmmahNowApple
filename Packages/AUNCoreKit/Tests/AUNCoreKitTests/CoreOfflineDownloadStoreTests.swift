import AUNCoreBridge
import AunCore
import Foundation
import Testing
import os

@testable import AUNCoreKit

struct CoreOfflineDownloadStoreTests {
    private static let defaultSettings = AunCore.OfflineDownloadSettings(
        wifiOnly: false, maxStorageBytes: nil, minFreeSpaceBytes: 0,
        autoDownloadEnabled: false, autoDownloadChargingOnly: false)

    private final class Toggle: @unchecked Sendable {
        private let state = OSAllocatedUnfairLock(initialState: true)
        var fail: Bool {
            get { state.withLock { $0 } }
            set { state.withLock { $0 = newValue } }
        }
    }

    private final class MockSyncService: OfflineDownloadsServicing, @unchecked Sendable {
        struct State {
            var revocationsError: (any Error)?
            var revocationsCalls = 0
            var availabilityCalls: [[String]] = []
            var unavailableIDs: Set<String> = []
            var revocationsPage = DownloadRevocationsPage(entries: [], cursor: 0, hasMore: false)
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        func configure(_ mutate: @Sendable (inout State) -> Void) {
            state.withLock { mutate(&$0) }
        }

        func snapshot() -> State {
            state.withLock { $0 }
        }

        func viewerFeatures() async throws -> UserFeatures { .none }
        func createDownload(videoId: String) async throws -> OfflineDownloadMedia { throw CoreError.featureOff }

        func fetchRevocations(since: UInt64) async throws -> DownloadRevocationsPage {
            try state.withLock { s in
                s.revocationsCalls += 1
                if let err = s.revocationsError { throw err }
                return s.revocationsPage
            }
        }

        func syncAvailability(videoIds: [String]) async throws -> [AvailabilitySyncDecision] {
            state.withLock { s in
                s.availabilityCalls.append(videoIds)
                return videoIds.map { id in
                    AvailabilitySyncDecision(
                        videoId: id, available: !s.unavailableIDs.contains(id),
                        reason: s.unavailableIDs.contains(id) ? "unavailable" : nil)
                }
            }
        }

        func fetchAudioStream(videoId: String, trackId: String?) async throws -> ListenAudioStream {
            throw CoreError.featureOff
        }
    }

    private struct StaticTokenAuth: AuthSessionProviding {
        var token: String?
        func accessToken() async throws -> String? { token }
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aun-core-dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private func seedCompletedDownload(
        in store: CoreOfflineDownloadStore,
        userID: String,
        videoID: String,
        withThumbnail: Bool = false
    ) throws -> (mediaURL: URL, thumbURL: URL?) {
        let relFolder = "users/\(userID)/\(videoID)"
        let folderURL = store.rootURL.appendingPathComponent(relFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let relMedia = "\(relFolder)/video.mp4"
        let mediaURL = store.rootURL.appendingPathComponent(relMedia)
        let bytes = Data("mp4-\(userID)-\(videoID)".utf8)
        try bytes.write(to: mediaURL)

        var relThumb: String?
        var thumbURL: URL?
        if withThumbnail {
            relThumb = "\(relFolder)/thumb.jpg"
            let url = store.rootURL.appendingPathComponent(relThumb!)
            try Data("thumb".utf8).write(to: url)
            thumbURL = url
        }

        let item = AunCore.OfflineDownloadItem(
            videoId: videoID,
            userId: userID,
            rung: "480p",
            title: "Title \(videoID)",
            channelId: nil,
            channelName: nil,
            thumbnailPath: relThumb,
            durationSeconds: 120,
            localPath: relMedia,
            bytesDownloaded: 0,
            totalBytes: UInt64(bytes.count),
            status: .queued,
            removedReason: nil,
            createdAtMs: 1_700_000_000_000,
            lastAccessedAtMs: 1_700_000_000_000,
            reservationId: 0,
            origin: .manual,
            autoSource: nil,
            publishedAtMs: nil)
        let reserve = try store.tryReserve(item: item, settings: Self.defaultSettings, network: .wifi)
        let resID = try #require(reserve.reservationId)
        let outcome = try store.markCompleted(
            userID: userID, videoID: videoID, reservationID: resID,
            finalBytes: UInt64(bytes.count), nowMs: 1_700_000_000_500)
        #expect(outcome == .updated)
        return (mediaURL, thumbURL)
    }

    @Test func opensRustAunDownloadsStoreAndAdvancesRevocationsCursor() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let store = try CoreOfflineDownloadStore(rootURL: dir)
            #expect(try store.revocationsCursor() == 0)
            #expect(try store.hasLocalDownloads() == false)

            let removed = try store.applyRevocations([DownloadRevocationEntry(seq: 12, videoId: "vid_x")], newCursor: 12)
            #expect(removed == 0)
            #expect(try store.revocationsCursor() == 12)
        }

        // Reload from disk after releasing the exclusive lock proves Rust manifest persisted the revocations cursor.
        let reloaded = try CoreOfflineDownloadStore(rootURL: dir)
        #expect(try reloaded.revocationsCursor() == 12)
    }

    /// Al Ummah Now's downloads stay where they were; another brand's go in a folder of its own.
    @Test func eachBrandHasItsOwnFolder() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var other = AppEnvironment.qa
        other.brand.id = "other"
        let mine = try CoreOfflineDownloadStore(rootURL: dir, environment: .qa)
        let theirs = try CoreOfflineDownloadStore(rootURL: dir, environment: other)
        #expect(mine.manifestURL.path == dir.appendingPathComponent("manifest.json").path)
        #expect(theirs.rootURL.path == dir.appendingPathComponent("aun-tenants/other").path)
    }

    @Test func listForUserAndVideoIDsStrictlyIsolateAccounts() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try CoreOfflineDownloadStore(rootURL: dir)
        try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_2")
        try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_1")
        try seedCompletedDownload(in: store, userID: "user-b", videoID: "vid_secret")

        #expect(try store.videoIDs(forUser: "user-a") == ["vid_1", "vid_2"])
        #expect(try store.listForUser(userID: "user-a").map(\.userId) == ["user-a", "user-a"])
        #expect(try store.videoIDs(forUser: "user-b") == ["vid_secret"])
        #expect(try store.videoIDs(forUser: "   ").isEmpty)
    }

    @Test func applyRevocationsDeletesFilesConfirmsRemovalAndAdvancesCursor() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try CoreOfflineDownloadStore(rootURL: dir)
        let files = try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_revoked", withThumbnail: true)
        #expect(try store.isPlayableOffline(userId: "user-a", videoId: "vid_revoked"))

        let removed = try store.applyRevocations(
            [DownloadRevocationEntry(seq: 10, videoId: "vid_revoked")], newCursor: 10)
        #expect(removed == 1)
        #expect(try store.revocationsCursor() == 10)
        #expect(try store.pendingDeletions().isEmpty)
        #expect(try !store.isPlayableOffline(userId: "user-a", videoId: "vid_revoked"))
        #expect(!FileManager.default.fileExists(atPath: files.mediaURL.path))
        #expect(!FileManager.default.fileExists(atPath: try #require(files.thumbURL).path))
    }

    @Test func failedAvailabilitySyncDeleteRetriesPendingDeletionsDuringSync() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let toggle = Toggle()
        let store = try CoreOfflineDownloadStore(
            rootURL: dir,
            fileRemover: { path in
                if toggle.fail { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(atPath: path)
            })
        let files = try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_unavail", withThumbnail: true)

        // Phase 1: availability sync marks record Removed, but disk deletion fails -> stays in pendingDeletions().
        let firstCount = try store.applyAvailabilitySync([
            AvailabilitySyncDecision(videoId: "vid_unavail", available: false, reason: "private")
        ])
        #expect(firstCount == 0)
        #expect(try store.listForUser(userID: "user-a").isEmpty)
        #expect(try store.pendingDeletions().map(\.videoId) == ["vid_unavail"])
        #expect(FileManager.default.fileExists(atPath: files.mediaURL.path))

        // Phase 2: once disk deletion can succeed, syncRevocationsAndAvailability drains pendingDeletions().
        toggle.fail = false
        let service = MockSyncService()
        let retried = try await store.syncRevocationsAndAvailability(using: service, forUser: "user-a")
        #expect(retried == 1)
        #expect(try store.pendingDeletions().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: files.mediaURL.path))
        #expect(!FileManager.default.fileExists(atPath: try #require(files.thumbURL).path))
    }

    @Test func failedRevocationDeleteHoldsCursorUntilRetrySucceeds() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let toggle = Toggle()
        let store = try CoreOfflineDownloadStore(
            rootURL: dir,
            fileRemover: { path in
                if toggle.fail { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(atPath: path)
            })
        let files = try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_csam")

        let removed1 = try store.applyRevocations(
            [DownloadRevocationEntry(seq: 42, videoId: "vid_csam")], newCursor: 42)
        #expect(removed1 == 0)
        #expect(try store.revocationsCursor() == 0)
        #expect(try store.pendingDeletions().map(\.videoId) == ["vid_csam"])
        #expect(FileManager.default.fileExists(atPath: files.mediaURL.path))

        toggle.fail = false
        #expect(try store.retryPendingDeletions() == 1)
        #expect(try store.pendingDeletions().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: files.mediaURL.path))

        _ = try store.applyRevocations([DownloadRevocationEntry(seq: 42, videoId: "vid_csam")], newCursor: 42)
        #expect(try store.revocationsCursor() == 42)
    }

    @Test func corruptManifestPurgesRegularAndDotPrefixedStagingOrphans() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let userFolder = dir.appendingPathComponent("users/u1/v1", isDirectory: true)
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        let regularOrphan = userFolder.appendingPathComponent("video.mp4")
        let dotStagedMP4 = userFolder.appendingPathComponent(".tmp.1234.mp4")
        let dotStagedThumb = userFolder.appendingPathComponent(".tmp.thumb.1234")
        try Data("orphan-video".utf8).write(to: regularOrphan)
        try Data("staged-video".utf8).write(to: dotStagedMP4)
        try Data("staged-thumb".utf8).write(to: dotStagedThumb)
        try Data("corrupt-json".utf8).write(to: dir.appendingPathComponent("manifest.json"))

        let store = try CoreOfflineDownloadStore(rootURL: dir)
        #expect(try !store.needsDiskReconciliation())
        #expect(!FileManager.default.fileExists(atPath: regularOrphan.path))
        #expect(!FileManager.default.fileExists(atPath: dotStagedMP4.path))
        #expect(!FileManager.default.fileExists(atPath: dotStagedThumb.path))
    }

    @Test func failedOrphanDeleteDoesNotMarkReconciledAndRetriesNextRun() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let userFolder = dir.appendingPathComponent("users/u1/v1", isDirectory: true)
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        let orphanFile = userFolder.appendingPathComponent(".tmp.crashed.mp4")
        try Data("must-not-survive".utf8).write(to: orphanFile)
        try Data("not-json".utf8).write(to: dir.appendingPathComponent("manifest.json"))

        let toggle = Toggle()
        do {
            let store = try CoreOfflineDownloadStore(
                rootURL: dir,
                fileRemover: { path in
                    if toggle.fail { throw CocoaError(.fileWriteNoPermission) }
                    try FileManager.default.removeItem(atPath: path)
                })
            // Deletion failed during init -> reconciliation MUST remain pending!
            #expect(try store.needsDiskReconciliation() == true)
            #expect(FileManager.default.fileExists(atPath: orphanFile.path))
        }

        // Re-opening after releasing lock still sees needsDiskReconciliation == true, then succeeds once unblocked.
        toggle.fail = false
        let reopened = try CoreOfflineDownloadStore(rootURL: dir)
        #expect(try reopened.needsDiskReconciliation() == false)
        #expect(!FileManager.default.fileExists(atPath: orphanFile.path))
    }

    @Test func availabilitySyncStillRunsWhenRevocationsThrows() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try CoreOfflineDownloadStore(rootURL: dir)
        let unavail = try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_deleted")
        let kept = try seedCompletedDownload(in: store, userID: "user-a", videoID: "vid_ok")

        let service = MockSyncService()
        service.configure {
            $0.revocationsError = CoreError.http(status: 500)
            $0.unavailableIDs = ["vid_deleted"]
        }

        await #expect(throws: CoreError.http(status: 500)) {
            _ = try await store.syncRevocationsAndAvailability(using: service, forUser: "user-a")
        }
        // Availability sync ran despite revocations failing and purged `vid_deleted` while keeping `vid_ok`.
        #expect(service.snapshot().availabilityCalls == [["vid_deleted", "vid_ok"]])
        #expect(!FileManager.default.fileExists(atPath: unavail.mediaURL.path))
        #expect(FileManager.default.fileExists(atPath: kept.mediaURL.path))
        #expect(try store.videoIDs(forUser: "user-a") == ["vid_ok"])
    }

    @Test func syncCoordinatorScopesToSignedInUserAndThrottlesForeground() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Pre-populate store for two accounts, then release lock so the coordinator opens it lazily off-main-thread.
        let userBFile: URL
        do {
            let setupStore = try CoreOfflineDownloadStore(rootURL: dir)
            _ = try seedCompletedDownload(in: setupStore, userID: "user-a", videoID: "vid_a1")
            _ = try seedCompletedDownload(in: setupStore, userID: "user-a", videoID: "vid_a2")
            userBFile = try seedCompletedDownload(in: setupStore, userID: "user-b", videoID: "vid_b_other").mediaURL
        }

        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
        let service = MockSyncService()
        service.configure { $0.unavailableIDs = ["vid_a2"] }
        let token = DeletionToken.fixture(accountID: "user-a", authTime: Date(timeIntervalSince1970: 1_700_000_000))
        let coordinator = CoreOfflineDownloadSyncCoordinator(
            rootURLProvider: { dir },
            service: service,
            auth: StaticTokenAuth(token: token),
            foregroundThrottleInterval: 300,
            now: { clock.withLock { $0 } })

        coordinator.warmUpInBackground()
        let first = await coordinator.syncForegroundIfNeeded()
        #expect(first.succeeded)
        #expect(!first.throttled)
        #expect(first.removedCount == 1)
        // Only user-a's IDs were sent; user-b's downloads were never leaked or touched.
        #expect(service.snapshot().availabilityCalls == [["vid_a1", "vid_a2"]])
        #expect(FileManager.default.fileExists(atPath: userBFile.path))

        // App switch 60s later is throttled (no network call).
        clock.withLock { $0 = $0.addingTimeInterval(60) }
        let throttled = await coordinator.syncForegroundIfNeeded()
        #expect(throttled.throttled)
        #expect(service.snapshot().revocationsCalls == 1)

        // Background refresh bypasses foreground throttle.
        let bg = await coordinator.syncBackground()
        #expect(bg.succeeded)
        #expect(!bg.throttled)
        #expect(service.snapshot().revocationsCalls == 2)
        #expect(service.snapshot().availabilityCalls == [["vid_a1", "vid_a2"], ["vid_a1"]])

        // After 5+ minutes, foreground sync runs again.
        clock.withLock { $0 = $0.addingTimeInterval(301) }
        let afterCooldown = await coordinator.syncForegroundIfNeeded()
        #expect(afterCooldown.succeeded)
        #expect(!afterCooldown.throttled)
        #expect(service.snapshot().revocationsCalls == 3)
    }
}
