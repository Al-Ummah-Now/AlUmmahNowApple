import AUNCoreBridge
import Foundation

/// Lazily opens `CoreOfflineDownloadStore` off the main thread and coordinates foreground/background
/// revocations + availability sync (E14-D8) with foreground throttling and per-user isolation.
public actor CoreOfflineDownloadSyncCoordinator {
    /// Minimum interval between foreground sync passes so rapid app switches do not hammer the API.
    public static let defaultForegroundThrottleInterval: TimeInterval = 5 * 60

    public struct SyncReport: Equatable, Sendable {
        public var removedCount: Int
        public var throttled: Bool
        public var skippedSignedOut: Bool
        public var succeeded: Bool

        public init(
            removedCount: Int = 0, throttled: Bool = false, skippedSignedOut: Bool = false, succeeded: Bool = true
        ) {
            self.removedCount = removedCount
            self.throttled = throttled
            self.skippedSignedOut = skippedSignedOut
            self.succeeded = succeeded
        }
    }

    private let rootURLProvider: @Sendable () -> URL?
    private let service: any OfflineDownloadsServicing
    private let auth: any AuthSessionProviding
    private let foregroundThrottleInterval: TimeInterval
    private let now: @Sendable () -> Date
    private let storeFactory: @Sendable (URL) throws -> CoreOfflineDownloadStore

    private var store: CoreOfflineDownloadStore?
    private var openTask: Task<CoreOfflineDownloadStore?, Never>?
    private var lastForegroundSyncAt: Date?
    private var isSyncing = false

    public init(
        rootURLProvider: @escaping @Sendable () -> URL?,
        service: any OfflineDownloadsServicing,
        auth: any AuthSessionProviding,
        foregroundThrottleInterval: TimeInterval = defaultForegroundThrottleInterval,
        now: @escaping @Sendable () -> Date = Date.init,
        storeFactory: @escaping @Sendable (URL) throws -> CoreOfflineDownloadStore = {
            try CoreOfflineDownloadStore(rootURL: $0)
        }
    ) {
        self.rootURLProvider = rootURLProvider
        self.service = service
        self.auth = auth
        self.foregroundThrottleInterval = foregroundThrottleInterval
        self.now = now
        self.storeFactory = storeFactory
    }

    /// Triggers store open + initial orphan reconciliation on a background utility task so app launch
    /// never performs disk I/O on the main thread.
    public nonisolated func warmUpInBackground() {
        Task.detached(priority: .utility) {
            _ = await self.ensureOpen()
        }
    }

    /// Returns the lazily opened store, opening it off the main thread on first access.
    public func ensureOpen() async -> CoreOfflineDownloadStore? {
        if let store { return store }
        if let openTask { return await openTask.value }
        let provider = rootURLProvider
        let factory = storeFactory
        let task = Task.detached(priority: .utility) { () -> CoreOfflineDownloadStore? in
            guard let dir = provider() else { return nil }
            return try? factory(dir)
        }
        openTask = task
        let opened = await task.value
        openTask = nil
        if let opened {
            store = opened
        }
        return store
    }

    /// Runs revocations + user-scoped availability sync on foreground activation, throttled by
    /// `foregroundThrottleInterval`.
    @discardableResult
    public func syncForegroundIfNeeded(maxPages: Int = 20) async -> SyncReport {
        if isSyncing {
            return SyncReport(throttled: true, succeeded: true)
        }
        let currentTime = now()
        if let last = lastForegroundSyncAt, currentTime.timeIntervalSince(last) < foregroundThrottleInterval {
            return SyncReport(throttled: true, succeeded: true)
        }
        return await runSync(recordForegroundTimestamp: true, maxPages: maxPages)
    }

    /// Runs revocations + user-scoped availability sync for `BGAppRefreshTask` (bypasses foreground throttle).
    @discardableResult
    public func syncBackground(maxPages: Int = 20) async -> SyncReport {
        await runSync(recordForegroundTimestamp: false, maxPages: maxPages)
    }

    private func runSync(recordForegroundTimestamp: Bool, maxPages: Int) async -> SyncReport {
        guard !isSyncing else {
            return SyncReport(throttled: true, succeeded: true)
        }
        isSyncing = true
        defer { isSyncing = false }

        guard let token = try? await auth.accessToken(), !token.isEmpty else {
            return SyncReport(skippedSignedOut: true, succeeded: true)
        }
        if recordForegroundTimestamp {
            lastForegroundSyncAt = now()
        }
        guard let store = await ensureOpen() else {
            return SyncReport(succeeded: false)
        }
        let userID = (try? await auth.currentUserID()) ?? nil
        do {
            let removed = try await store.syncRevocationsAndAvailability(
                using: service, forUser: userID, maxPages: maxPages)
            return SyncReport(removedCount: removed, succeeded: true)
        } catch {
            return SyncReport(succeeded: false)
        }
    }
}
