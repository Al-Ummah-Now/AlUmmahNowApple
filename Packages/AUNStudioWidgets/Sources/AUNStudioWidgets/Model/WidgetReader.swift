import AUNCoreBridge
import Foundation

/// Reads what the placed widgets need from the services the app already has, once for all of them.
///
/// The days of the longest period in use (and as many before it) serve every widget with daily numbers. They are read
/// whole once an hour; in between only yesterday and today are, and take the place of the stored ones. Rankings and the
/// audience are sums over whole periods, so they are read at most every 15 minutes.
public struct WidgetReader: Sendable {
    static let wholeEvery: TimeInterval = 3600
    static let periodSumsEvery: TimeInterval = 15 * 60
    static let topCount = 5

    let source: WidgetSource
    let store: WidgetSnapshotStore

    public init(source: WidgetSource, store: WidgetSnapshotStore) {
        self.source = source
        self.store = store
    }

    /// The channel with new numbers, and the first failure that a later try could mend. What failed keeps its last
    /// numbers and their time.
    public struct Reading: Sendable {
        public var channel: WidgetChannel
        public var failure: (any Error)?
    }

    /// `everything`: also what was read a moment ago ("Update now"). Throws only when the sign-in ended.
    public func read(
        _ channel: WidgetChannel, for needs: Set<WidgetNeed>, everything: Bool = false, now: Date = Date()
    ) async throws -> Reading {
        var reading = Reading(channel: channel.keepingWhatIsAllowed(), failure: nil)
        if channel.canSeeNumbers {
            await attempt(&reading) { try await readDays(&$0, needs, everything: everything, now: now) }
            await attempt(&reading) { try await readLatest(&$0, needs, now: now) }
            for period in WidgetNeed.periods {
                await attempt(&reading) { try await readTop(&$0, period, needs, everything: everything, now: now) }
                await attempt(&reading) { try await readAudience(&$0, period, needs, everything: everything, now: now) }
            }
        }
        if channel.canSeeLive { await attempt(&reading, live: true) { try await readLive(&$0, needs, now: now) } }
        if (reading.failure as? CoreError) == .signInRequired { throw CoreError.signInRequired }
        return reading
    }

    /// One part of a reading. A refusal takes the numbers away at once; any other failure leaves them as they are.
    private func attempt(
        _ reading: inout Reading, live: Bool = false, _ part: (inout WidgetChannel) async throws -> Void
    ) async {
        guard (reading.failure as? CoreError) != .signInRequired, live || reading.channel.canSeeNumbers else { return }
        do {
            try await part(&reading.channel)
        } catch let error as CoreError where Self.isRefusal(error) {
            if live { reading.channel.canSeeLive = false } else { reading.channel.canSeeNumbers = false }
            reading.channel = reading.channel.keepingWhatIsAllowed()
        } catch {
            if reading.failure == nil || (error as? CoreError) == .signInRequired { reading.failure = error }
        }
    }

    static func isRefusal(_ error: CoreError) -> Bool { error == .forbidden || error.hidesEntryPoint }

    // MARK: Parts

    private func readDays(_ channel: inout WidgetChannel, _ needs: Set<WidgetNeed>, everything: Bool, now: Date) async throws {
        let daily: Set<StudioWidgetKind> = [.overview, .views, .subscribers, .watchTime]
        var longest = needs.filter { daily.contains($0.kind) }.map(\.period.rawValue).max() ?? 0
        // The latest video is shown next to the channel's average, which any answer about the channel carries.
        if longest == 0, needs.contains(where: { $0.kind == .latest }) { longest = AnalyticsRange.days7.rawValue }
        guard longest > 0 else { return }
        let count = longest * 2
        if !everything, let known = channel.days, known.days.count >= count,
            now.timeIntervalSince(known.readWholeAt) < Self.wholeEvery, known.readWholeAt <= now
        {
            let recent = try await source.days(channel.id, Self.lastDays(2, now: now))
            if let merged = known.merging(recent, readAt: now) {
                channel.days = merged
                return
            }
        }
        let stats = try await source.stats(channel.id, Self.lastDays(count, now: now))
        channel.days = WidgetDays(stats, readAt: now)
    }

    private func readLatest(_ channel: inout WidgetChannel, _ needs: Set<WidgetNeed>, now: Date) async throws {
        guard needs.contains(where: { $0.kind == .latest }) else { return }
        guard let video = try await source.latest(channel.id) else {
            channel.latest = WidgetLatest(readAt: now, video: nil)
            return
        }
        let art = await saveArt(video.thumbnailURL)
        channel.latest = WidgetLatest(
            readAt: now,
            video: WidgetVideo(
                id: video.id, title: video.title, titleLocalized: video.titleLocalized, views: video.views, likes: video.likes,
                comments: video.comments, published: video.dateCreated, art: art))
    }

    private func readTop(
        _ channel: inout WidgetChannel, _ period: AnalyticsRange, _ needs: Set<WidgetNeed>, everything: Bool, now: Date
    ) async throws {
        guard needs.contains(where: { $0.kind == .topVideos && $0.period == period }) else { return }
        guard everything || Self.isDue(channel.top[period.rawValue]?.readAt, now: now) else { return }
        let top = try await source.top(channel.id, period.periods(now: now).current, Self.topCount)
        var videos: [WidgetVideo] = []
        for video in top where video.periodViews > 0 {
            videos.append(
                WidgetVideo(
                    id: video.videoID, title: video.title, titleLocalized: video.titleLocalized, views: video.periodViews,
                    art: await saveArt(video.thumbnailURL)))
        }
        channel.top[period.rawValue] = WidgetTop(readAt: now, videos: videos)
    }

    private func readAudience(
        _ channel: inout WidgetChannel, _ period: AnalyticsRange, _ needs: Set<WidgetNeed>, everything: Bool, now: Date
    ) async throws {
        guard needs.contains(where: { $0.kind == .audience && $0.period == period }) else { return }
        guard everything || Self.isDue(channel.audience[period.rawValue]?.readAt, now: now) else { return }
        let stats = try await source.days(channel.id, period.periods(now: now).current)
        channel.audience[period.rawValue] = WidgetAudience(stats.audience ?? AudienceStats(totalViews: 0), readAt: now)
    }

    private func readLive(_ channel: inout WidgetChannel, _ needs: Set<WidgetNeed>, now: Date) async throws {
        guard needs.contains(where: { $0.kind == .live }) else { return }
        let streams = try await source.streams(channel.id)
        let upcoming = streams.compactMap { stream -> WidgetLive.Upcoming? in
            guard stream.status == .scheduled, let starts = stream.scheduledStart, starts > now else { return nil }
            return WidgetLive.Upcoming(title: stream.title, starts: starts)
        }.sorted { $0.starts < $1.starts }
        var onAir: WidgetLive.OnAir?
        if let stream = streams.first(where: { $0.status == .live }) {
            let state = try await source.liveState(stream.id, channel.id)
            if state.status == .live {
                onAir = WidgetLive.OnAir(
                    title: stream.title, viewers: state.viewers, startedAt: state.startedAt ?? stream.startedAt)
            }
        }
        channel.live = WidgetLive(readAt: now, onAir: onAir, upcoming: Array(upcoming.prefix(3)))
    }

    // MARK: Helpers

    private static func isDue(_ readAt: Date?, now: Date) -> Bool {
        guard let readAt, readAt <= now else { return true }
        return now.timeIntervalSince(readAt) >= periodSumsEvery
    }

    /// Today (UTC) and the `count` − 1 days before it, as `AnalyticsRange` counts them.
    static func lastDays(_ count: Int, now: Date) -> DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let today = calendar.startOfDay(for: now)
        return DateInterval(start: calendar.date(byAdding: .day, value: -(count - 1), to: today) ?? today, end: max(today, now))
    }

    /// Saves a channel's picture for the widgets and for the list of channels in their edit sheet.
    public func savePicture(_ url: URL) async { _ = await saveArt(url, pixels: WidgetSnapshotStore.picturePixels) }

    /// The saved file's name; nil when there is no picture or it could not be read. The widget draws its own then.
    private func saveArt(_ url: URL?, pixels: Int = WidgetSnapshotStore.artPixels) async -> String? {
        guard let url else { return nil }
        let name = WidgetSnapshotStore.artName(url)
        if store.hasArt(name) { return name }
        do {
            return try store.saveArt(try await source.art(url), name: name, pixels: pixels) ? name : nil
        } catch {
            return nil
        }
    }
}
