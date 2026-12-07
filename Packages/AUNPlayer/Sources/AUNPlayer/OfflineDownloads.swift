import AUNCoreBridge
import AVFoundation
import Foundation

public enum OfflineDownloadStatus: String, Codable, Hashable, Sendable {
    case ready
    case removed
}

/// Plain-file local offline download record (E14-D1 / E14-D5):
/// - Single progressive `video.mp4` file per `(userId, videoId)`, no encryption, no DRM, no audio-only `.m4a` ladder.
/// - Never persists signed URLs; both `relativeFilePath` and `thumbnailRelativePath` are stored relative to `rootURL`
///   so iOS app-container UUID changes never break artwork or leak files.
public struct OfflineDownloadRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(userId):\(videoId)" }
    public var userId: String
    public var videoId: String
    public var title: String
    public var titleAr: String?
    public var channelName: String?
    /// Relative path inside the download root (`users/<user>/<video>/thumb`), never an absolute path or HTTP(S) URL.
    public var thumbnailRelativePath: String?
    public var durationSeconds: Double?
    /// Server-chosen progressive rung label (e.g. `"480p"`), informational only.
    public var rung: String?
    /// Relative path inside the download root (`users/<user>/<video>/video.mp4`).
    public var relativeFilePath: String
    public var bytes: Int64
    public var downloadedAtMs: Int64
    public var lastAccessedAtMs: Int64
    public var status: OfflineDownloadStatus

    public var isPlayable: Bool { status == .ready }
}

public struct OfflineDownloadSettings: Codable, Hashable, Sendable {
    public static let defaultMaxStorageBytes: Int64 = 2 * 1024 * 1024 * 1024

    public var wifiOnly: Bool
    public var maxStorageBytes: Int64
    public var autoDownloadEnabled: Bool

    public init(
        wifiOnly: Bool = true,
        maxStorageBytes: Int64 = defaultMaxStorageBytes,
        autoDownloadEnabled: Bool = false
    ) {
        self.wifiOnly = wifiOnly
        self.maxStorageBytes = maxStorageBytes
        self.autoDownloadEnabled = autoDownloadEnabled
    }
}

public enum OfflineDownloadError: Error, Equatable, Sendable {
    case featureOff
    case invalidInput
    case signedURLForbidden
    case notFound
    case storageBudgetExceeded
}

public enum DownloadTransferAllowance: Equatable, Sendable {
    case allowed
    case blockedFeatureOff
    case blockedOffline
    case blockedWifiOnly
}

public enum OfflineDownloadPolicy {
    public static func canDownload(
        featureEnabled: Bool,
        isSignedIn: Bool = true,
        isKidsMode: Bool = false,
        settings: OfflineDownloadSettings,
        isConnected: Bool,
        isUnmeteredWifi: Bool
    ) -> DownloadTransferAllowance {
        if !featureEnabled || !isSignedIn || isKidsMode { return .blockedFeatureOff }
        if !isConnected { return .blockedOffline }
        if settings.wifiOnly && !isUnmeteredWifi { return .blockedWifiOnly }
        return .allowed
    }
}

public struct OfflineDownloadRequest: Hashable, Sendable {
    public var userId: String
    public var videoId: String
    public var title: String
    public var titleAr: String?
    public var channelName: String?
    /// Optional local thumbnail file URL to import into the per-user/per-video folder, or a relative path.
    /// HTTP(S) URLs are rejected case-insensitively.
    public var thumbnailSourcePath: String?
    public var durationSeconds: Double?
    public var rung: String?

    public init(
        userId: String,
        videoId: String,
        title: String,
        titleAr: String? = nil,
        channelName: String? = nil,
        thumbnailSourcePath: String? = nil,
        durationSeconds: Double? = nil,
        rung: String? = nil
    ) {
        self.userId = userId
        self.videoId = videoId
        self.title = title
        self.titleAr = titleAr
        self.channelName = channelName
        self.thumbnailSourcePath = thumbnailSourcePath
        self.durationSeconds = durationSeconds
        self.rung = rung
    }
}

private struct ManifestEnvelope: Codable {
    var version: Int
    var revocationsCursor: UInt64
    var items: [OfflineDownloadRecord]
}

/// Plain-file local download store excluded from iCloud backups (E14-S9, E14-D1, E14-D5, E14-D8):
/// - Stores plain progressive R2 `video.mp4` files inside collision-free `users/<user>/<video>/` directories.
/// - Stores relative file & thumbnail paths (container-safe across iOS app updates) and rejects HTTP(S) URLs case-insensitively.
/// - Two-phase deletion: failed file deletes stay `.removed` and retry on load/sync instead of losing track of files.
/// - Corrupt manifest / orphan reconciliation: deletes unlisted files under `rootURL/users` on load.
/// - Atomic re-download via temp staging + `replaceItemAt` so a failed download never destroys the saved copy.
/// - Persists the monotonic `revocationsCursor` advanced only after revoked files are confirmed deleted.
public actor OfflineDownloadStore {
    public let rootURL: URL
    private let usersRootURL: URL
    private let manifestURL: URL
    private let clockMs: @Sendable () -> Int64
    private let fileRemover: @Sendable (URL) throws -> Void

    public private(set) var offlineDownloadsEnabled: Bool
    public private(set) var isKidsMode: Bool
    public private(set) var settings: OfflineDownloadSettings
    public private(set) var revocationsCursor: UInt64 = 0
    private var records: [String: OfflineDownloadRecord] = [:]

    public init(
        rootURL: URL,
        offlineDownloadsEnabled: Bool = false,
        isKidsMode: Bool = false,
        settings: OfflineDownloadSettings = OfflineDownloadSettings(),
        clockMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        fileRemover: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) throws {
        self.rootURL = rootURL
        self.usersRootURL = rootURL.appendingPathComponent("users", isDirectory: true)
        self.manifestURL = rootURL.appendingPathComponent("manifest.json")
        self.offlineDownloadsEnabled = offlineDownloadsEnabled
        self.isKidsMode = isKidsMode
        self.settings = settings
        self.clockMs = clockMs
        self.fileRemover = fileRemover

        try FileManager.default.createDirectory(at: usersRootURL, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableRoot = rootURL
        try? mutableRoot.setResourceValues(resourceValues)

        var loadedCursor: UInt64 = 0
        var loadedRecords: [String: OfflineDownloadRecord] = [:]
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            if let data = try? Data(contentsOf: manifestURL),
                let env = try? JSONDecoder().decode(ManifestEnvelope.self, from: data)
            {
                loadedCursor = env.revocationsCursor
                for rec in env.items {
                    let key = Self.recordKey(userId: rec.userId, videoId: rec.videoId)
                    let fileURL = rootURL.appendingPathComponent(rec.relativeFilePath)
                    if rec.status == .removed {
                        loadedRecords[key] = rec
                    } else if FileManager.default.fileExists(atPath: fileURL.path) {
                        loadedRecords[key] = rec
                    }
                }
            } else {
                // Corrupt manifest: start clean and purge all unlisted files on disk below so no revoked media survives.
                try? FileManager.default.removeItem(at: manifestURL)
            }
        }

        // Retry any pending `.removed` deletes and remove unlisted/orphan files on disk.
        Self.cleanupOrphansAndPending(
            rootURL: rootURL, usersRootURL: usersRootURL, records: &loadedRecords, fileRemover: fileRemover)
        if !loadedRecords.isEmpty || loadedCursor > 0 {
            try? Self.writeManifest(url: manifestURL, cursor: loadedCursor, records: loadedRecords)
        }
        self.revocationsCursor = loadedCursor
        self.records = loadedRecords
    }

    private static func recordKey(userId: String, videoId: String) -> String {
        "\(userId)\u{1F}\(videoId)"
    }

    /// Collision-proof hex-encoded folder component so `(a_b, c)` and `(a, b_c)` never map to the same directory.
    private static func folderSegment(_ value: String) -> String {
        // swiftlint:disable display_format
        Data(value.utf8).map { String(format: "%02x", $0) }.joined()
        // swiftlint:enable display_format
    }

    private static func validateID(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 256 else { throw OfflineDownloadError.invalidInput }
        return trimmed
    }

    private static func isRemoteURLString(_ value: String) -> Bool {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    public func setFeatureEnabled(_ enabled: Bool) {
        offlineDownloadsEnabled = enabled
    }

    public func setKidsMode(_ enabled: Bool) {
        isKidsMode = enabled
    }

    /// Wires `offlineDownloads` from `GET /api/me/features`.
    public func applyFeatures(_ features: UserFeatures, isKidsMode: Bool = false) {
        offlineDownloadsEnabled = features.isOn(.offlineDownloads)
        self.isKidsMode = isKidsMode
    }

    public func updateSettings(_ newSettings: OfflineDownloadSettings) throws {
        settings = newSettings
        _ = retryPendingRemovals()
        try persistManifest()
    }

    /// Saves a downloaded temporary progressive MP4 file (`URLSessionDownloadTask`) as `video.mp4`.
    /// Moves via atomic staging + `replaceItemAt` so re-downloading never loses the previous file on disk-full failure.
    @discardableResult
    public func saveFromFile(_ request: OfflineDownloadRequest, sourceURL: URL) throws -> OfflineDownloadRecord {
        guard offlineDownloadsEnabled && !isKidsMode else { throw OfflineDownloadError.featureOff }
        let userId = try Self.validateID(request.userId)
        let videoId = try Self.validateID(request.videoId)
        if let thumb = request.thumbnailSourcePath, Self.isRemoteURLString(thumb) {
            throw OfflineDownloadError.signedURLForbidden
        }
        _ = retryPendingRemovals()

        let rKey = Self.recordKey(userId: userId, videoId: videoId)
        let used = totalUsedBytes() - (records[rKey]?.isPlayable == true ? (records[rKey]?.bytes ?? 0) : 0)
        let incomingSize =
            ((try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        if settings.maxStorageBytes > 0 && incomingSize > 0 && used + incomingSize > settings.maxStorageBytes {
            throw OfflineDownloadError.storageBudgetExceeded
        }

        let itemFolderRel = "users/\(Self.folderSegment(userId))/\(Self.folderSegment(videoId))"
        let itemFolder = rootURL.appendingPathComponent(itemFolderRel, isDirectory: true)
        try FileManager.default.createDirectory(at: itemFolder, withIntermediateDirectories: true)

        let relMediaPath = "\(itemFolderRel)/video.mp4"
        let destURL = rootURL.appendingPathComponent(relMediaPath)
        let stagedURL = itemFolder.appendingPathComponent(".tmp.\(UUID().uuidString).mp4")
        do {
            try FileManager.default.moveItem(at: sourceURL, to: stagedURL)
        } catch {
            // Cross-volume source fallback: stage by copy, never touching existing `destURL`.
            try FileManager.default.copyItem(at: sourceURL, to: stagedURL)
        }
        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                _ = try FileManager.default.replaceItemAt(destURL, withItemAt: stagedURL)
            } else {
                try FileManager.default.moveItem(at: stagedURL, to: destURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            throw error
        }

        var thumbRel: String?
        if let thumbSource = request.thumbnailSourcePath, !thumbSource.isEmpty {
            thumbRel = try importThumbnail(thumbSource, intoFolderRel: itemFolderRel, folderURL: itemFolder)
        }

        let ts = clockMs()
        let record = OfflineDownloadRecord(
            userId: userId,
            videoId: videoId,
            title: request.title,
            titleAr: request.titleAr,
            channelName: request.channelName,
            thumbnailRelativePath: thumbRel,
            durationSeconds: request.durationSeconds,
            rung: request.rung,
            relativeFilePath: relMediaPath,
            bytes: incomingSize,
            downloadedAtMs: ts,
            lastAccessedAtMs: ts,
            status: .ready
        )
        records[rKey] = record
        try persistManifest()
        return record
    }

    private func importThumbnail(_ source: String, intoFolderRel folderRel: String, folderURL: URL) throws -> String {
        guard !Self.isRemoteURLString(source) else { throw OfflineDownloadError.signedURLForbidden }
        let normalized = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.contains("..") else { throw OfflineDownloadError.invalidInput }
        let destRel = "\(folderRel)/thumb"
        let destURL = rootURL.appendingPathComponent(destRel)
        let sourceURL = normalized.hasPrefix("/") ? URL(fileURLWithPath: normalized) : rootURL.appendingPathComponent(normalized)
        if sourceURL.standardizedFileURL != destURL.standardizedFileURL,
            FileManager.default.fileExists(atPath: sourceURL.path)
        {
            let staged = folderURL.appendingPathComponent(".tmp.thumb.\(UUID().uuidString)")
            try FileManager.default.copyItem(at: sourceURL, to: staged)
            if FileManager.default.fileExists(atPath: destURL.path) {
                _ = try FileManager.default.replaceItemAt(destURL, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: destURL)
            }
        }
        return destRel
    }

    /// Resolves a record's container-safe local thumbnail URL if present on disk.
    public func thumbnailURL(for record: OfflineDownloadRecord) -> URL? {
        guard let rel = record.thumbnailRelativePath, !rel.isEmpty else { return nil }
        let url = rootURL.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Returns the local `file://` URL for direct `AVPlayer` playback.
    /// Gated on `offlineDownloadsEnabled` and `!isKidsMode` just like `playableDownloads`.
    public func localFileURL(userId: String, videoId: String) throws -> URL {
        guard offlineDownloadsEnabled && !isKidsMode else { throw OfflineDownloadError.featureOff }
        let rKey = Self.recordKey(userId: userId, videoId: videoId)
        guard var rec = records[rKey], rec.isPlayable else { throw OfflineDownloadError.notFound }
        let fileURL = rootURL.appendingPathComponent(rec.relativeFilePath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { throw OfflineDownloadError.notFound }
        rec.lastAccessedAtMs = clockMs()
        records[rKey] = rec
        try persistManifest()
        return fileURL
    }

    /// Creates a standard `AVURLAsset` pointing directly at the plain local `video.mp4` file.
    public func makePlayableAsset(userId: String, videoId: String) throws -> AVURLAsset {
        AVURLAsset(url: try localFileURL(userId: userId, videoId: videoId))
    }

    public func playableDownloads(userId: String) -> [OfflineDownloadRecord] {
        guard offlineDownloadsEnabled && !isKidsMode else { return [] }
        return records.values
            .filter { $0.userId == userId && $0.isPlayable }
            .sorted { $0.downloadedAtMs > $1.downloadedAtMs }
    }

    public func allDownloads(userId: String? = nil) -> [OfflineDownloadRecord] {
        records.values
            .filter { (userId == nil || $0.userId == userId) && $0.isPlayable }
            .sorted { $0.downloadedAtMs > $1.downloadedAtMs }
    }

    public func pendingRemovalsCount() -> Int {
        records.values.filter { $0.status == .removed }.count
    }

    public func allVideoIDsForSync() -> [String] {
        Array(Set(records.values.filter(\.isPlayable).map(\.videoId))).sorted()
    }

    public func hasLocalDownloads() -> Bool {
        !records.isEmpty
    }

    public func totalUsedBytes() -> Int64 {
        records.values.filter(\.isPlayable).reduce(0) { $0 + $1.bytes }
    }

    @discardableResult
    public func remove(userId: String, videoId: String) throws -> Bool {
        let rKey = Self.recordKey(userId: userId, videoId: videoId)
        guard records[rKey] != nil else { return false }
        markAndDelete(keys: [rKey])
        try persistManifest()
        return true
    }

    /// Applies urgent/CSAM revocations from `GET /api/v1/downloads/revocations?since=<seq>` (E14-D8).
    /// Runs even when `offlineDownloadsEnabled == false`. Only advances `revocationsCursor` once all
    /// revoked files are confirmed deleted on disk.
    @discardableResult
    public func applyRevocations(_ entries: [DownloadRevocationEntry], newCursor: UInt64) throws -> Int {
        let revokedVideoIDs = Set(entries.map(\.videoId))
        let matchingKeys = records.filter { revokedVideoIDs.contains($0.value.videoId) }.map(\.key)
        markAndDelete(keys: matchingKeys)
        let stillPendingForRevoked = records.values.contains {
            $0.status == .removed && revokedVideoIDs.contains($0.videoId)
        }
        if !stillPendingForRevoked && newCursor > revocationsCursor {
            revocationsCursor = newCursor
        }
        try persistManifest()
        return matchingKeys.count
    }

    /// Applies hygiene availability sync decisions from `POST /api/v1/downloads/sync`.
    /// Runs even when `offlineDownloadsEnabled == false`.
    @discardableResult
    public func applyAvailabilitySync(_ decisions: [AvailabilitySyncDecision]) throws -> Int {
        let unavailable = Set(decisions.filter { !$0.available }.map(\.videoId))
        let matchingKeys = records.filter { unavailable.contains($0.value.videoId) }.map(\.key)
        guard !matchingKeys.isEmpty else { return 0 }
        markAndDelete(keys: matchingKeys)
        try persistManifest()
        return matchingKeys.count
    }

    @discardableResult
    public func clearForUser(_ userId: String) throws -> Int {
        let keys = records.filter { $0.value.userId == userId }.map(\.key)
        guard !keys.isEmpty else { return 0 }
        markAndDelete(keys: keys)
        try persistManifest()
        return keys.count
    }

    @discardableResult
    public func retryPendingRemovals() -> Int {
        let pendingKeys = records.filter { $0.value.status == .removed }.map(\.key)
        var cleared = 0
        for key in pendingKeys {
            if let rec = records[key], deleteRecordFiles(rec) {
                records.removeValue(forKey: key)
                cleared += 1
            }
        }
        if cleared > 0 { try? persistManifest() }
        return cleared
    }

    public func wipeAll() {
        let allKeys = Array(records.keys)
        markAndDelete(keys: allKeys)
        if records.isEmpty {
            try? FileManager.default.removeItem(at: manifestURL)
        } else {
            try? persistManifest()
        }
    }

    private func markAndDelete(keys: [String]) {
        for key in keys {
            guard var rec = records[key] else { continue }
            rec.status = .removed
            records[key] = rec
            if deleteRecordFiles(rec) {
                records.removeValue(forKey: key)
            }
        }
    }

    private func deleteRecordFiles(_ rec: OfflineDownloadRecord) -> Bool {
        Self.deleteFiles(for: rec, rootURL: rootURL, fileRemover: fileRemover)
    }

    private static func deleteFiles(
        for rec: OfflineDownloadRecord, rootURL: URL, fileRemover: @Sendable (URL) throws -> Void
    ) -> Bool {
        var allGone = true
        let mediaURL = rootURL.appendingPathComponent(rec.relativeFilePath)
        if FileManager.default.fileExists(atPath: mediaURL.path) {
            do { try fileRemover(mediaURL) } catch { allGone = false }
        }
        if let thumbRel = rec.thumbnailRelativePath {
            let thumbURL = rootURL.appendingPathComponent(thumbRel)
            if FileManager.default.fileExists(atPath: thumbURL.path) {
                do { try fileRemover(thumbURL) } catch { allGone = false }
            }
        }
        return allGone
    }

    private static func cleanupOrphansAndPending(
        rootURL: URL, usersRootURL: URL, records: inout [String: OfflineDownloadRecord],
        fileRemover: @Sendable (URL) throws -> Void
    ) {
        let pendingKeys = records.filter { $0.value.status == .removed }.map(\.key)
        for key in pendingKeys {
            if let rec = records[key], deleteFiles(for: rec, rootURL: rootURL, fileRemover: fileRemover) {
                records.removeValue(forKey: key)
            }
        }
        var knownPaths = Set<String>()
        for rec in records.values {
            knownPaths.insert(rootURL.appendingPathComponent(rec.relativeFilePath).standardizedFileURL.path)
            if let thumbRel = rec.thumbnailRelativePath {
                knownPaths.insert(rootURL.appendingPathComponent(thumbRel).standardizedFileURL.path)
            }
        }
        // Do NOT pass `.skipsHiddenFiles`: crashed dot-prefixed staging files (`.tmp.<uuid>.mp4`, `.tmp.thumb.<uuid>`)
        // must be swept so they can never survive a revocation purge or corrupt-manifest cleanup.
        guard
            let enumerator = FileManager.default.enumerator(
                at: usersRootURL, includingPropertiesForKeys: [.isRegularFileKey], options: [])
        else { return }
        for case let fileURL as URL in enumerator {
            let isFile = (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isFile && !knownPaths.contains(fileURL.standardizedFileURL.path) {
                try? fileRemover(fileURL)
            }
        }
    }

    private func persistManifest() throws {
        try Self.writeManifest(url: manifestURL, cursor: revocationsCursor, records: records)
    }

    private static func writeManifest(url: URL, cursor: UInt64, records: [String: OfflineDownloadRecord]) throws {
        let env = ManifestEnvelope(version: 4, revocationsCursor: cursor, items: Array(records.values))
        let data = try JSONEncoder().encode(env)
        try data.write(to: url, options: [.atomic])
    }
}
