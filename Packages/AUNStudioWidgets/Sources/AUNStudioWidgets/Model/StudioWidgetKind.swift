import AUNCoreBridge
import Foundation

/// The widgets Studio has. The raw value is WidgetKit's `kind`: changing one empties the widgets people already placed.
public enum StudioWidgetKind: String, CaseIterable, Codable, Sendable {
    case overview = "studio.overview"
    case views = "studio.views"
    case subscribers = "studio.subscribers"
    case watchTime = "studio.watchTime"
    case latest = "studio.latest"
    case topVideos = "studio.topVideos"
    case live = "studio.live"
    case audience = "studio.audience"

    /// The strings' part of the key: `widget.<name>.title`, `widget.<name>.about`.
    public var name: String { String(rawValue.dropFirst("studio.".count)) }

    /// Whether the widget has a period to pick. The latest video and the live stream have none.
    public var hasPeriod: Bool { self != .latest && self != .live }

    var icon: String {
        switch self {
        case .overview: "chart.bar.xaxis"
        case .views: "eye.fill"
        case .subscribers: "person.2.fill"
        case .watchTime: "clock.fill"
        case .latest: "play.rectangle.fill"
        case .topVideos: "list.number"
        case .live: "dot.radiowaves.left.and.right"
        case .audience: "globe"
        }
    }
}

/// One of the daily numbers, as the Analytics page counts them.
public enum WidgetMetric: String, CaseIterable, Sendable {
    case views, subscribers, watchTime

    public func value(_ day: WidgetDay) -> Double {
        switch self {
        case .views: Double(day.views)
        case .subscribers: Double(day.subscribers)
        case .watchTime: day.watchTime
        }
    }
}

/// A widget someone placed, and so what the app has to read for it.
public struct WidgetNeed: Hashable, Sendable {
    public var kind: StudioWidgetKind
    /// Nil follows the channel open in Studio.
    public var channelID: String?
    public var period: AnalyticsRange

    public init(kind: StudioWidgetKind, channelID: String? = nil, period: AnalyticsRange = .days28) {
        self.kind = kind
        self.channelID = channelID
        self.period = period
    }

    /// The periods the widgets offer. A year is left to the Analytics page: against the year before it, it would take
    /// more days than the server gives in one answer.
    public static let periods: [AnalyticsRange] = [.days7, .days28, .days90]
}
