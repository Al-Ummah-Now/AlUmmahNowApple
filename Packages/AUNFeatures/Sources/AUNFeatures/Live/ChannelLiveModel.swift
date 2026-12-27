import AUNCoreBridge
import Foundation
import Observation

/// What is live on one channel's page: on air now, coming, and past streams that can be watched. It is read apart from
/// the page's videos and posts, so neither waits for the other or fails with it.
@MainActor @Observable
public final class ChannelLiveModel {
    public private(set) var onAir: [LiveStream] = []
    /// The soonest first.
    public private(set) var upcoming: [LiveStream] = []
    /// Over, with a recording; the newest first.
    public var past: [LiveStream] {
        let known = Set(newest.map(\.id))
        return newest + older.filter { !known.contains($0.id) }
    }
    /// Something could not be read and there is nothing earlier to show in its place.
    public private(set) var hasFailed = false
    public private(set) var isLoadingMore = false

    private var newest: [LiveStream] = []
    /// What "Load more" added under the first page.
    private var older: [LiveStream] = []
    private var pastNext: String?
    private var read: Set<LiveStatus> = []
    /// The last read left something out: the next one reads everything again.
    private var isIncomplete = false
    private var latest = 0
    private var wait: TimeInterval?
    private let channelID: String
    private let live: any LiveServicing
    private let now: @Sendable () -> Date

    /// Between reads while the page is on screen. Only what is on air is asked for then: one call a minute.
    nonisolated static let interval: TimeInterval = 60
    /// A stream this long past its time never started (the server's rule for a channel's live section).
    nonisolated static let neverStarted: TimeInterval = 6 * 3600
    /// Pages of ended streams read in a row to find the first recordings.
    nonisolated static let pagesForRecordings = 3

    public init(channelID: String, live: any LiveServicing, now: @escaping @Sendable () -> Date = { Date() }) {
        self.channelID = channelID
        self.live = live
        self.now = now
    }

    public var isEmpty: Bool { onAir.isEmpty && upcoming.isEmpty && newest.isEmpty && older.isEmpty }
    public var hasReadOnAir: Bool { read.contains(.live) }
    public var hasMorePast: Bool { pastNext != nil }

    /// Reads now and then once a minute, until the page's task is cancelled.
    public func follow() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(max(Self.interval, wait ?? 0)))
            if Task.isCancelled { return }
            await refresh()
        }
    }

    /// Everything. The latest read is the one that is shown.
    public func load() async {
        latest += 1
        let load = latest
        async let onAirNow = answer { try await self.live.channelStreams(channelID: self.channelID, status: .live, cursor: nil) }
        async let scheduled = answer {
            try await self.live.channelStreams(channelID: self.channelID, status: .scheduled, cursor: nil)
        }
        async let ended = answer { try await self.recordings(after: nil) }
        let (current, next, over) = await (onAirNow, scheduled, ended)
        guard load == latest, !Task.isCancelled else { return }
        wait = nil
        isIncomplete = false
        if let page = take(current, .live) { onAir = page.streams.filter { $0.status == .live } }
        if let page = take(next, .scheduled) { upcoming = coming(page.streams) }
        if let page = take(over, .ended) {
            newest = page.streams
            if older.isEmpty { pastNext = page.next }
        }
        hasFailed = !read.isSuperset(of: [.live, .scheduled, .ended])
    }

    /// What is on air, and everything again when that changed: a stream that ended has become a recording.
    func refresh() async {
        if isIncomplete { return await load() }
        latest += 1
        let load = latest
        let answered = await answer {
            try await self.live.channelStreams(channelID: self.channelID, status: .live, cursor: nil)
        }
        guard load == latest, !Task.isCancelled else { return }
        wait = nil
        guard let page = take(answered, .live) else { return }
        let current = page.streams.filter { $0.status == .live }
        let changed = Set(current.map(\.id)) != Set(onAir.map(\.id))
        onAir = current
        if changed { await self.load() }
    }

    public func loadMorePast() async {
        guard let cursor = pastNext, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await recordings(after: cursor), cursor == pastNext else { return }
        let known = Set(past.map(\.id))
        older += page.streams.filter { !known.contains($0.id) }
        pastNext = page.next
    }

    private func coming(_ streams: [LiveStream]) -> [LiveStream] {
        let oldest = now().addingTimeInterval(-Self.neverStarted)
        return streams.filter { $0.status == .scheduled && ($0.scheduledStart ?? .distantFuture) > oldest }
            .sorted { ($0.scheduledStart ?? .distantFuture) < ($1.scheduledStart ?? .distantFuture) }
    }

    private func recordings(after cursor: String?) async throws -> ChannelStreamsPage {
        var cursor = cursor
        var found: [LiveStream] = []
        for _ in 0..<Self.pagesForRecordings {
            let page = try await live.channelStreams(channelID: channelID, status: .ended, cursor: cursor)
            found += page.streams.filter(\.hasRecording)
            cursor = page.next
            if !found.isEmpty || cursor == nil { break }
        }
        let date = { (stream: LiveStream) in stream.endedAt ?? stream.startedAt ?? .distantPast }
        return ChannelStreamsPage(streams: found.sorted { date($0) > date($1) }, next: cursor)
    }

    private func answer(
        _ call: @MainActor () async throws -> ChannelStreamsPage
    ) async -> Result<ChannelStreamsPage, any Error> {
        do { return .success(try await call()) } catch { return .failure(error) }
    }

    /// The page, or nil when what was read before stays. Live switched off is an empty page.
    private func take(_ answer: Result<ChannelStreamsPage, any Error>, _ status: LiveStatus) -> ChannelStreamsPage? {
        switch answer {
        case .success(let page):
            read.insert(status)
            return page
        case .failure(CoreError.featureOff), .failure(CoreError.notFound):
            read.insert(status)
            if status == .ended { (older, pastNext) = ([], nil) }
            return ChannelStreamsPage(streams: [])
        case .failure(let error):
            AUNLog.network.error("A channel's \(status.rawValue, privacy: .public) streams failed: \(error)")
            isIncomplete = true
            if let refused = error as? LiveRefused {
                wait = max(wait ?? 0, LiveWatchModel.pollAfter(refused.retryAfter) ?? 0)
            }
            return nil
        }
    }
}
