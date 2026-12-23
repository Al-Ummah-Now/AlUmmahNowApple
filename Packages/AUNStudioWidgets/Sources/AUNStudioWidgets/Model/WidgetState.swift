import AUNCoreBridge
import Foundation

/// What a widget has to say: its channel's numbers, or one plain sentence about why there are none.
public enum WidgetState: Equatable, Sendable {
    case ready(WidgetChannel)
    /// Studio has not run since the widget was added, so there is nothing to read yet.
    case neverOpened
    case signedOut
    /// The channel is known and its numbers are on their way: Studio reads them the next time it runs.
    case waiting
    /// The person's role in the channel has no Analytics (or no live streams).
    case noAccess
    /// The picked channel is no longer one of the person's: removed, or they left it.
    case channelGone
    case noChannel
    case noVideos

    public static func of(_ snapshot: WidgetSnapshot?, need: WidgetNeed) -> WidgetState {
        guard let snapshot else { return .neverOpened }
        guard snapshot.status == .signedIn else { return .signedOut }
        guard let channel = snapshot.channel(need.channelID) else {
            return need.channelID == nil ? .noChannel : .channelGone
        }
        if need.kind == .live {
            guard channel.canSeeLive else { return .noAccess }
            return channel.live == nil ? .waiting : .ready(channel)
        }
        guard channel.canSeeNumbers else { return .noAccess }
        switch need.kind {
        case .live: return .waiting
        case .latest:
            guard let latest = channel.latest else { return .waiting }
            return latest.video == nil ? .noVideos : .ready(channel)
        case .topVideos: return channel.top[need.period.rawValue] == nil ? .waiting : .ready(channel)
        case .audience: return channel.audience[need.period.rawValue] == nil ? .waiting : .ready(channel)
        case .overview, .views, .subscribers, .watchTime:
            guard let days = channel.days, days.numbers(need.period) != nil else { return .waiting }
            return days.videos == 0 ? .noVideos : .ready(channel)
        }
    }

    /// The strings' part of the key (`widget.state.<name>`); nil while there are numbers.
    var key: String? {
        switch self {
        case .ready: nil
        case .neverOpened: "widget.state.neverOpened"
        case .signedOut: "widget.state.signedOut"
        case .waiting: "widget.state.waiting"
        case .noAccess: "widget.state.noAccess"
        case .channelGone: "widget.state.channelGone"
        case .noChannel: "widget.state.noChannel"
        case .noVideos: "widget.state.noVideos"
        }
    }

    var icon: String {
        switch self {
        case .ready, .waiting, .neverOpened: "arrow.clockwise"
        case .signedOut: "person.crop.circle"
        case .noAccess: "lock"
        case .channelGone, .noChannel: "rectangle.slash"
        case .noVideos: "play.rectangle"
        }
    }
}

extension WidgetChannel {
    /// When what `kind` shows was read.
    public func readAt(_ need: WidgetNeed) -> Date? {
        switch need.kind {
        case .overview, .views, .subscribers, .watchTime: days?.readAt
        case .latest: latest?.readAt
        case .topVideos: top[need.period.rawValue]?.readAt
        case .audience: audience[need.period.rawValue]?.readAt
        case .live: live?.readAt
        }
    }
}

extension WidgetNeed {
    /// The page in Studio with the same numbers.
    public func link(_ snapshot: WidgetSnapshot?) -> URL? {
        guard let snapshot else { return nil }
        let channel = snapshot.status == .signedIn ? snapshot.channel(channelID) : nil
        let link: StudioLink =
            switch kind {
            case .live: StudioLink(channelID: channel?.id, section: channel == nil ? .home : .live)
            case .latest:
                StudioLink(
                    channelID: channel?.id, section: channel == nil ? .home : .analytics, videoID: channel?.latest?.video?.id)
            default:
                StudioLink(
                    channelID: channel?.id, section: channel == nil ? .home : .analytics, period: channel == nil ? nil : period)
            }
        return link.url(host: snapshot.host)
    }
}
