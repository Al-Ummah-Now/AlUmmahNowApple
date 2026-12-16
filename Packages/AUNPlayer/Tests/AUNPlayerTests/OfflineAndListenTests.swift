import AUNCoreBridge
import AUNDesign
import Foundation
import Testing
import os

@testable import AUNPlayer

struct OfflineAndListenTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aun-dl-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeTempFile(_ data: Data, dir: URL, name: String = UUID().uuidString) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    @Test func plainProgressiveMP4DownloadPlaysDirectlyAndIsExcludedFromBackup() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        let src = try writeTempFile(Data("progressive-mp4-bytes".utf8), dir: dir, name: "in.mp4")

        let record = try await store.saveFromFile(
            OfflineDownloadRequest(
                userId: "user-1", videoId: "vid-1", title: "Tafsir Ep 1", titleAr: "تفسير ١",
                channelName: "Al Ummah Now", durationSeconds: 1800, rung: "480p"),
            sourceURL: src)
        #expect(record.relativeFilePath.hasSuffix("/video.mp4"))
        #expect(record.isPlayable)

        let url = try await store.localFileURL(userId: "user-1", videoId: "vid-1")
        #expect(try Data(contentsOf: url) == Data("progressive-mp4-bytes".utf8))
        let backup = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(backup == true)
    }

    @Test func localFileURLRespectsFeatureSwitchAndKidsMode() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        let src = try writeTempFile(Data(repeating: 1, count: 64), dir: dir, name: "in.mp4")
        _ = try await store.saveFromFile(
            OfflineDownloadRequest(userId: "u1", videoId: "v1", title: "Seerah, part 1"), sourceURL: src)

        await store.setFeatureEnabled(false)
        await #expect(throws: OfflineDownloadError.featureOff) {
            _ = try await store.localFileURL(userId: "u1", videoId: "v1")
        }
        #expect(await store.playableDownloads(userId: "u1").isEmpty)

        await store.setFeatureEnabled(true)
        await store.setKidsMode(true)
        await #expect(throws: OfflineDownloadError.featureOff) {
            _ = try await store.localFileURL(userId: "u1", videoId: "v1")
        }
    }

    @Test func rejectsHTTPThumbnailCaseInsensitivelyAndIsolatesUsersWithoutFolderCollision() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        let src1 = try writeTempFile(Data("one".utf8), dir: dir, name: "1.mp4")
        await #expect(throws: OfflineDownloadError.signedURLForbidden) {
            _ = try await store.saveFromFile(
                OfflineDownloadRequest(
                    userId: "a_b", videoId: "c", title: "Bad", thumbnailSourcePath: "HTTPS://cdn.example/x.jpg"),
                sourceURL: src1)
        }

        let thumbA = try writeTempFile(Data("thumb-bytes".utf8), dir: dir, name: "thumb-src.jpg")
        let rec1 = try await store.saveFromFile(
            OfflineDownloadRequest(
                userId: "a_b", videoId: "c", title: "One", thumbnailSourcePath: thumbA.path),
            sourceURL: src1)
        let src2 = try writeTempFile(Data("two".utf8), dir: dir, name: "2.mp4")
        let rec2 = try await store.saveFromFile(
            OfflineDownloadRequest(
                userId: "a", videoId: "b_c", title: "Two", thumbnailSourcePath: thumbA.path),
            sourceURL: src2)
        #expect(rec1.relativeFilePath != rec2.relativeFilePath)
        #expect(rec1.thumbnailRelativePath != rec2.thumbnailRelativePath)
        #expect(rec1.thumbnailRelativePath?.hasPrefix("/") == false)

        // Removing user "a_b" leaves user "a"'s media and thumbnail intact.
        let cleared = try await store.clearForUser("a_b")
        #expect(cleared == 1)
        #expect(await store.playableDownloads(userId: "a_b").isEmpty)
        #expect(await store.playableDownloads(userId: "a").count == 1)
        #expect(await store.thumbnailURL(for: rec2) != nil)
    }

    @Test func failedDeleteStaysRemovedAndRetriesUntilDiskIsClean() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        final class FailToggle: @unchecked Sendable {
            private let lock = NSLock()
            var fail = true
            func set(_ v: Bool) { lock.withLock { fail = v } }
            func shouldFail() -> Bool { lock.withLock { fail } }
        }
        let toggle = FailToggle()
        let store = try OfflineDownloadStore(
            rootURL: dir, offlineDownloadsEnabled: true,
            fileRemover: { url in
                if toggle.shouldFail() { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: url)
            })
        let src = try writeTempFile(Data("keep-me".utf8), dir: dir, name: "src.mp4")
        let rec = try await store.saveFromFile(
            OfflineDownloadRequest(userId: "u1", videoId: "v_revoked", title: "Revoked"), sourceURL: src)

        // Revocation delete fails: record stays `.removed`, cursor does NOT advance.
        _ = try await store.applyRevocations([DownloadRevocationEntry(seq: 7, videoId: "v_revoked")], newCursor: 7)
        #expect(await store.pendingRemovalsCount() == 1)
        #expect(await store.revocationsCursor == 0)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(rec.relativeFilePath).path))

        // Once disk deletion succeeds, retry clears the record and subsequent revocation advances cursor.
        toggle.set(false)
        #expect(await store.retryPendingRemovals() == 1)
        #expect(await store.pendingRemovalsCount() == 0)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(rec.relativeFilePath).path))
        _ = try await store.applyRevocations([DownloadRevocationEntry(seq: 7, videoId: "v_revoked")], newCursor: 7)
        #expect(await store.revocationsCursor == 7)
    }

    @Test func manifestReloadAndCorruptManifestDeletesOrphans() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store1 = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        let src = try writeTempFile(Data("persisted".utf8), dir: dir, name: "src.mp4")
        let rec = try await store1.saveFromFile(
            OfflineDownloadRequest(userId: "u1", videoId: "v1", title: "Saved"), sourceURL: src)

        // Reload preserves valid record.
        let store2 = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        #expect(await store2.playableDownloads(userId: "u1").count == 1)

        // Corrupt manifest deletes unlisted files (including dot-prefixed staging files) on load.
        let stagingDir = dir.appendingPathComponent("users/7531/7631", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let dotStaged = stagingDir.appendingPathComponent(".tmp.crashed.mp4")
        try Data("staged".utf8).write(to: dotStaged)
        try Data("not-valid-json".utf8).write(to: dir.appendingPathComponent("manifest.json"))
        let store3 = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        #expect(await store3.playableDownloads(userId: "u1").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(rec.relativeFilePath).path))
        #expect(!FileManager.default.fileExists(atPath: dotStaged.path))
    }

    @Test func syncCoordinatorStillRunsAvailabilitySyncWhenRevocationsThrows() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        struct FailingRevocationsService: OfflineDownloadsServicing {
            func viewerFeatures() async throws -> UserFeatures { .none }
            func createDownload(videoId: String) async throws -> OfflineDownloadMedia { throw CoreError.featureOff }
            func fetchRevocations(since: UInt64) async throws -> DownloadRevocationsPage {
                throw CoreError.http(status: 500)
            }
            func syncAvailability(videoIds: [String]) async throws -> [AvailabilitySyncDecision] {
                videoIds.map { AvailabilitySyncDecision(videoId: $0, available: $0 != "v_private", reason: "private") }
            }
            func fetchAudioStream(videoId: String, trackId: String?) async throws -> ListenAudioStream {
                throw CoreError.featureOff
            }
        }

        let store = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        for id in ["v_private", "v_ok"] {
            let src = try writeTempFile(Data(id.utf8), dir: dir, name: "\(id).mp4")
            _ = try await store.saveFromFile(
                OfflineDownloadRequest(userId: "u1", videoId: id, title: id), sourceURL: src)
        }

        let coordinator = OfflineDownloadSyncCoordinator(service: FailingRevocationsService(), store: store)
        await #expect(throws: CoreError.http(status: 500)) {
            _ = try await coordinator.runRevocationsAndSync(forUser: "u1")
        }
        #expect(await store.allDownloads(userId: "u1").map(\.videoId) == ["v_ok"])
    }

    @Test func syncCoordinatorPurgesRevokedAndUnavailableEvenWhenFeatureOff() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        struct MockSyncService: OfflineDownloadsServicing {
            func viewerFeatures() async throws -> UserFeatures { .none }
            func createDownload(videoId: String) async throws -> OfflineDownloadMedia { throw CoreError.featureOff }
            func fetchRevocations(since: UInt64) async throws -> DownloadRevocationsPage {
                since == 0
                    ? DownloadRevocationsPage(
                        entries: [DownloadRevocationEntry(seq: 5, videoId: "v_revoked")], cursor: 5, hasMore: false)
                    : DownloadRevocationsPage(entries: [], cursor: since, hasMore: false)
            }
            func syncAvailability(videoIds: [String]) async throws -> [AvailabilitySyncDecision] {
                videoIds.map { AvailabilitySyncDecision(videoId: $0, available: $0 != "v_private", reason: "unavailable") }
            }
            func fetchAudioStream(videoId: String, trackId: String?) async throws -> ListenAudioStream {
                throw CoreError.featureOff
            }
        }

        let store = try OfflineDownloadStore(rootURL: dir, offlineDownloadsEnabled: true)
        for id in ["v_revoked", "v_private", "v_ok"] {
            let src = try writeTempFile(Data(id.utf8), dir: dir, name: "\(id).mp4")
            _ = try await store.saveFromFile(
                OfflineDownloadRequest(userId: "u1", videoId: id, title: id), sourceURL: src)
        }
        // Turn feature OFF — cleanup MUST still run per E14-D8.
        await store.setFeatureEnabled(false)
        let coordinator = OfflineDownloadSyncCoordinator(service: MockSyncService(), store: store)
        let summary = try await coordinator.runRevocationsAndSync()
        #expect(summary.revokedRemoved == 1)
        #expect(summary.syncRemoved == 1)
        #expect(summary.finalCursor == 5)
        #expect(await store.allDownloads(userId: "u1").map(\.videoId) == ["v_ok"])
    }

    @MainActor
    @Test func listenModeGatesSignInKidsModeRevertsOnSwitchOffAndFiresEndOfEpisode() {
        let now = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
        let controller = PlayerController(subtitleLoader: { _ in "" })
        let manager = ListenModeManager(listenModeEnabled: false, isSignedIn: false, now: { now.withLock { $0 } })
        manager.attach(controller: controller)

        // Signed-out or switch-off cannot enter audio-only.
        manager.setAudioOnly(true)
        #expect(!manager.isAudioOnly)
        #expect(!controller.isAudioOnly)

        // Signed-in + feature on -> single-track video enables audio-only on controller.
        manager.applyContext(features: UserFeatures(on: [.listenMode]), isSignedIn: true, isKidsMode: false)
        manager.setAudioOnly(true)
        #expect(manager.isAudioOnly)
        #expect(controller.isAudioOnly)

        // Turning feature off cleanly reverts controller back to video mode (never strands player).
        manager.setFeatureEnabled(false)
        #expect(!manager.isAudioOnly)
        #expect(!controller.isAudioOnly)

        // Timed sleep timer & end-of-episode sleep timer both clear cleanly.
        manager.setFeatureEnabled(true)
        manager.setSleepTimer(.minutes(15), scheduleClock: false)
        #expect(!manager.tickSleepTimer())
        now.withLock { $0 = $0.addingTimeInterval(15 * 60 + 1) }
        #expect(manager.tickSleepTimer())
        #expect(!manager.sleepTimer.isActive)

        manager.setSleepTimer(.endOfEpisode)
        #expect(manager.handleEpisodeEnded())
        #expect(!manager.sleepTimer.isActive)

        // Enabling Kids Mode immediately reverts active audio-only playback and cancels sleep timer.
        manager.setAudioOnly(true)
        manager.setSleepTimer(.minutes(30), scheduleClock: false)
        #expect(manager.isAudioOnly)
        #expect(controller.isAudioOnly)
        manager.setKidsMode(true)
        #expect(!manager.canUseListenMode)
        #expect(!manager.isAudioOnly)
        #expect(!controller.isAudioOnly)
        #expect(!manager.sleepTimer.isActive)
    }

    @Test func carPlayTabsRespectListenModeSignInAndLocalization() {
        let builder = CarPlayLibraryBuilder()
        let offTabs = builder.buildTabs(
            input: CarPlayLibraryInput(),
            features: UserFeatures(on: [.offlineDownloads]),
            isSignedIn: true,
            language: .ar)
        #expect(offTabs.isEmpty)

        let signedOutTabs = builder.buildTabs(
            input: CarPlayLibraryInput(),
            features: UserFeatures(on: [.listenMode, .offlineDownloads]),
            isSignedIn: false,
            language: .ar)
        #expect(signedOutTabs.isEmpty)

        let tabs = builder.buildTabs(
            input: CarPlayLibraryInput(),
            features: UserFeatures(on: [.listenMode, .offlineDownloads]),
            isSignedIn: true,
            language: .ar)
        #expect(tabs.count == 4)
        #expect(tabs[0].title == L10n(.ar)("carplay.tab.continue"))
        #expect(CarPlayFeatureFlag.isEnabled == false)
    }
}
