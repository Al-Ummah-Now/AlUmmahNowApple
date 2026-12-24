import AUNCoreBridge
import AUNWidgetParts
import Foundation

/// Everything the widgets show, as the app last left it: numbers and public titles, no account and no token. The widget
/// extension only reads it.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// A file with another version is no file: the app writes a new one the next time it reads.
    public static let currentVersion = 1

    public enum Status: String, Codable, Sendable { case signedOut, signedIn }

    public var version = Self.currentVersion
    public var status: Status
    /// The app's own language and site theme, so the widgets match it.
    public var language: AppLanguage
    public var themeID: String
    public var frequency: WidgetFrequency
    /// The site the links open (`StudioLink.url`).
    public var host: String
    /// The channel open in Studio, which a widget without a channel of its own follows.
    public var currentChannelID: String?
    public var channels: [WidgetChannel]

    public init(
        status: Status, language: AppLanguage, themeID: String, frequency: WidgetFrequency = .balanced, host: String,
        currentChannelID: String? = nil, channels: [WidgetChannel] = []
    ) {
        self.status = status
        self.language = language
        self.themeID = themeID
        self.frequency = frequency
        self.host = host
        self.currentChannelID = currentChannelID
        self.channels = channels
    }

    /// The channel a widget shows: its own, else the one open in Studio, else the first with numbers to show.
    public func channel(_ id: String?) -> WidgetChannel? {
        if let id { return channels.first { $0.id == id } }
        return channels.first { $0.id == currentChannelID } ?? channels.first(where: \.canSeeNumbers) ?? channels.first
    }

    /// Then every widget says whose numbers it shows.
    public var hasSeveralChannels: Bool { channels.count > 1 }
}

extension WidgetSnapshot {
    /// The same snapshot with every reading's time taken out: two that are equal look the same but for the time.
    public var withoutTimes: WidgetSnapshot {
        var copy = self
        for index in copy.channels.indices {
            copy.channels[index].days?.readAt = .distantPast
            copy.channels[index].days?.readWholeAt = .distantPast
            copy.channels[index].latest?.readAt = .distantPast
            copy.channels[index].live?.readAt = .distantPast
            for key in copy.channels[index].top.keys { copy.channels[index].top[key]?.readAt = .distantPast }
            for key in copy.channels[index].audience.keys { copy.channels[index].audience[key]?.readAt = .distantPast }
        }
        return copy
    }
}

/// A channel of the signed-in person, with what was read for it.
public struct WidgetChannel: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var nameLocalized: LocalizedText?
    /// The file of its picture in the shared folder.
    public var picture: String?
    /// The person's role may see Analytics. Without it nothing is read, and the widget says so.
    public var canSeeNumbers: Bool
    /// The person's role manages live streams.
    public var canSeeLive: Bool
    public var days: WidgetDays?
    public var latest: WidgetLatest?
    /// Per period in days.
    public var top: [Int: WidgetTop]
    public var audience: [Int: WidgetAudience]
    public var live: WidgetLive?

    public init(
        id: String, name: String, nameLocalized: LocalizedText? = nil, canSeeNumbers: Bool = true, canSeeLive: Bool = true,
        days: WidgetDays? = nil, latest: WidgetLatest? = nil, top: [Int: WidgetTop] = [:],
        audience: [Int: WidgetAudience] = [:], live: WidgetLive? = nil
    ) {
        self.id = id
        self.name = name
        self.nameLocalized = nameLocalized
        self.canSeeNumbers = canSeeNumbers
        self.canSeeLive = canSeeLive
        self.days = days
        self.latest = latest
        self.top = top
        self.audience = audience
        self.live = live
    }

    public init(_ channel: StudioChannel) {
        self.init(
            id: channel.id, name: channel.name, nameLocalized: channel.nameLocalized,
            canSeeNumbers: channel.can("analytics.view"), canSeeLive: !channel.isSuspended && channel.can("live.manage"))
    }

    public func displayName(_ language: AppLanguage) -> String {
        nameLocalized?.value(for: language, fallback: name) ?? name
    }

    /// Without what the person may no longer see.
    public func keepingWhatIsAllowed() -> WidgetChannel {
        var channel = self
        if !canSeeNumbers {
            channel.days = nil
            channel.latest = nil
            channel.top = [:]
            channel.audience = [:]
        }
        if !canSeeLive { channel.live = nil }
        return channel
    }

    /// The pictures the channel's widgets draw.
    var artNames: Set<String> {
        let videos = [latest?.video].compactMap(\.self) + top.values.flatMap(\.videos)
        return Set((videos.map(\.art) + [picture]).compactMap(\.self))
    }
}

/// One UTC day of a channel, as the server counts it.
public struct WidgetDay: Codable, Equatable, Sendable {
    /// `YYYY-MM-DD`.
    public var date: String
    public var views: Int
    public var subscribers: Int
    /// Seconds.
    public var watchTime: Double

    public init(date: String, views: Int, subscribers: Int = 0, watchTime: Double = 0) {
        self.date = date
        self.views = views
        self.subscribers = subscribers
        self.watchTime = watchTime
    }

    init(_ metric: DailyMetric) {
        self.init(
            date: String(metric.date.prefix(10)), views: metric.views, subscribers: metric.subscribers,
            watchTime: metric.watchTime)
    }

    /// The day's start (UTC).
    public var start: Date? { try? Date(date + "T00:00:00Z", strategy: .iso8601) }
}

/// A channel's daily numbers and lifetime totals.
public struct WidgetDays: Codable, Equatable, Sendable {
    public var readAt: Date
    /// When every day was last read. Between those reads only the last two days are, as the others hardly change.
    public var readWholeAt: Date
    public var subscribers: Int
    public var videos: Int
    /// Lifetime views over lifetime videos, as the server rounds it; nil without a video.
    public var averageViews: Int?
    /// Every day in order, the last one the day of the reading.
    public var days: [WidgetDay]

    public init(
        readAt: Date, readWholeAt: Date? = nil, subscribers: Int, videos: Int, averageViews: Int? = nil, days: [WidgetDay]
    ) {
        self.readAt = readAt
        self.readWholeAt = readWholeAt ?? readAt
        self.subscribers = subscribers
        self.videos = videos
        self.averageViews = averageViews
        self.days = days
    }

    public init(_ stats: ChannelStats, readAt: Date) {
        self.init(
            readAt: readAt, subscribers: stats.totalSubscribers, videos: stats.totalVideos,
            averageViews: stats.totalVideos > 0
                ? Int((Double(stats.totalViews) / Double(stats.totalVideos)).rounded()) : nil,
            days: stats.daily.map(WidgetDay.init).sorted { $0.date < $1.date })
    }

    /// With the days of `recent` in place of the stored ones, and as many days as before. Nil when there would be a gap.
    func merging(_ recent: ChannelStats, readAt: Date) -> WidgetDays? {
        let new = recent.daily.map(WidgetDay.init).sorted { $0.date < $1.date }
        guard let first = new.first, let last = days.last, first.date <= last.date else { return nil }
        var merged = self
        merged.days = Array((days.filter { $0.date < first.date } + new).suffix(days.count))
        merged.subscribers = recent.totalSubscribers
        merged.videos = recent.totalVideos
        merged.readAt = readAt
        return merged
    }

    /// The period and the one before it, cut from the same days the Analytics page asks for.
    public func numbers(_ period: AnalyticsRange) -> WidgetNumbers? {
        let count = period.rawValue
        guard days.count >= count else { return nil }
        let before = days.dropLast(count)
        return WidgetNumbers(
            period: period, days: Array(days.suffix(count)), previous: before.count >= count ? Array(before.suffix(count)) : nil)
    }
}

/// A period's numbers with the same sums and the same comparison as the Analytics page.
public struct WidgetNumbers: Equatable, Sendable {
    public var period: AnalyticsRange
    public var days: [WidgetDay]
    public var previous: [WidgetDay]?

    public func values(_ metric: WidgetMetric) -> [Double] { days.map(metric.value) }
    public func total(_ metric: WidgetMetric) -> Double { values(metric).reduce(0, +) }

    public func previousTotal(_ metric: WidgetMetric) -> Double? { previous?.map(metric.value).reduce(0, +) }

    /// The last day (UTC) is still being counted.
    public func lastIsOpen(at now: Date) -> Bool { days.last?.isOpen(at: now) ?? false }

    /// The average of every weekday, from the week's first day. The day still being counted is left out: half a day would
    /// pull its weekday down.
    public func weekdays(
        _ metric: WidgetMetric, now: Date, firstWeekday: Int = Calendar.current.firstWeekday
    ) -> [(weekday: Int, average: Double)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var sums: [Int: (total: Double, count: Int)] = [:]
        for day in days where !day.isOpen(at: now) {
            guard let start = day.start else { continue }
            let weekday = calendar.component(.weekday, from: start)
            let sum = sums[weekday] ?? (0, 0)
            sums[weekday] = (sum.total + metric.value(day), sum.count + 1)
        }
        return (0..<7).map { offset in
            let weekday = (firstWeekday - 1 + offset) % 7 + 1
            let sum = sums[weekday] ?? (0, 0)
            return (weekday, sum.total / Double(max(sum.count, 1)))
        }
    }

    /// As a fraction; nil when there is nothing to compare with.
    public func change(_ metric: WidgetMetric) -> Double? {
        previousTotal(metric).flatMap { periodChange(total(metric), $0) }
    }

    /// The day with the most, nil when every day is zero.
    public func best(_ metric: WidgetMetric) -> WidgetDay? {
        guard let best = days.max(by: { metric.value($0) < metric.value($1) }), metric.value(best) > 0 else { return nil }
        return best
    }

    public func average(_ metric: WidgetMetric) -> Double { days.isEmpty ? 0 : total(metric) / Double(days.count) }

    /// Seconds watched per view, as the server counts a video's average view; nil without a view.
    public var averageView: Double? {
        let views = total(.views)
        return views > 0 ? total(.watchTime) / views : nil
    }
}

/// A video as a row or a card.
public struct WidgetVideo: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var titleLocalized: LocalizedText?
    public var views: Int
    public var likes: Int
    public var comments: Int
    public var published: Date?
    /// The file of its picture in the shared folder.
    public var art: String?

    public init(
        id: String, title: String, titleLocalized: LocalizedText? = nil, views: Int, likes: Int = 0, comments: Int = 0,
        published: Date? = nil, art: String? = nil
    ) {
        self.id = id
        self.title = title
        self.titleLocalized = titleLocalized
        self.views = views
        self.likes = likes
        self.comments = comments
        self.published = published
        self.art = art
    }

    public func displayTitle(_ language: AppLanguage) -> String {
        titleLocalized?.value(for: language, fallback: title) ?? title
    }
}

public struct WidgetLatest: Codable, Equatable, Sendable {
    public var readAt: Date
    /// Nil: the channel has no public video yet.
    public var video: WidgetVideo?

    public init(readAt: Date, video: WidgetVideo?) {
        self.readAt = readAt
        self.video = video
    }
}

public struct WidgetTop: Codable, Equatable, Sendable {
    public var readAt: Date
    public var videos: [WidgetVideo]

    public init(readAt: Date, videos: [WidgetVideo]) {
        self.readAt = readAt
        self.videos = videos
    }
}

public struct WidgetAudience: Codable, Equatable, Sendable {
    public var readAt: Date
    public var totalViews: Int
    public var countries: [AudienceStats.Row]
    public var devices: [AudienceStats.Row]

    public init(readAt: Date, totalViews: Int, countries: [AudienceStats.Row], devices: [AudienceStats.Row]) {
        self.readAt = readAt
        self.totalViews = totalViews
        self.countries = countries
        self.devices = devices
    }

    /// At most `count` rows. The countries left out are in the last one, the remainder, so the rows still add up.
    func topCountries(_ count: Int) -> [AudienceStats.Row] {
        guard countries.count > count, count > 0 else { return countries }
        // The server's own remainder stays at the end.
        let named = countries.filter { $0.key != AudienceStats.otherKey }
        let shown = named.prefix(count - 1)
        let rest = named.dropFirst(count - 1) + countries.filter { $0.key == AudienceStats.otherKey }
        return shown + [
            AudienceStats.Row(
                key: AudienceStats.otherKey, views: rest.reduce(0) { $0 + $1.views }, share: rest.reduce(0) { $0 + $1.share })
        ]
    }

    init(_ stats: AudienceStats, readAt: Date) {
        self.init(
            readAt: readAt, totalViews: stats.totalViews,
            countries: AudienceStats.rows(stats.countries, totalViews: stats.totalViews, limit: 5),
            devices: AudienceStats.rows(stats.devices, totalViews: stats.totalViews, limit: 4))
    }
}

/// The channel's stream on air, else its next ones.
public struct WidgetLive: Codable, Equatable, Sendable {
    public struct OnAir: Codable, Equatable, Sendable {
        public var title: String
        public var viewers: Int?
        public var startedAt: Date?

        public init(title: String, viewers: Int?, startedAt: Date?) {
            self.title = title
            self.viewers = viewers
            self.startedAt = startedAt
        }
    }

    public struct Upcoming: Codable, Equatable, Sendable {
        public var title: String
        public var starts: Date

        public init(title: String, starts: Date) {
            self.title = title
            self.starts = starts
        }
    }

    public var readAt: Date
    public var onAir: OnAir?
    /// Soonest first, at most three.
    public var upcoming: [Upcoming]

    public init(readAt: Date, onAir: OnAir? = nil, upcoming: [Upcoming] = []) {
        self.readAt = readAt
        self.onAir = onAir
        self.upcoming = upcoming
    }
}
