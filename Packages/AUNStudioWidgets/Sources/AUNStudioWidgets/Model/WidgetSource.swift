import AUNCoreBridge
import Foundation

/// The calls the widgets' numbers come from: the ones Studio's own pages make, with the same sign-in.
public struct WidgetSource: Sendable {
    /// The channel's days and lifetime totals (`GET /api/analytics/channels/:id`).
    public var stats: @Sendable (_ channelID: String, _ period: DateInterval) async throws -> ChannelStats
    /// The same without the lifetime view count, which takes the server less work.
    public var days: @Sendable (_ channelID: String, _ period: DateInterval) async throws -> ChannelStats
    public var top: @Sendable (_ channelID: String, _ period: DateInterval, _ limit: Int) async throws -> [VideoStats]
    /// The newest public video.
    public var latest: @Sendable (_ channelID: String) async throws -> StudioVideo?
    public var streams: @Sendable (_ channelID: String) async throws -> [StudioLiveStream]
    public var liveState: @Sendable (_ streamID: String, _ channelID: String) async throws -> StudioLiveState
    /// A thumbnail's bytes.
    public var art: @Sendable (URL) async throws -> Data

    public init(
        stats: @escaping @Sendable (String, DateInterval) async throws -> ChannelStats,
        days: @escaping @Sendable (String, DateInterval) async throws -> ChannelStats,
        top: @escaping @Sendable (String, DateInterval, Int) async throws -> [VideoStats],
        latest: @escaping @Sendable (String) async throws -> StudioVideo?,
        streams: @escaping @Sendable (String) async throws -> [StudioLiveStream],
        liveState: @escaping @Sendable (String, String) async throws -> StudioLiveState,
        art: @escaping @Sendable (URL) async throws -> Data
    ) {
        self.stats = stats
        self.days = days
        self.top = top
        self.latest = latest
        self.streams = streams
        self.liveState = liveState
        self.art = art
    }

    /// The numbers are read as `accountID`; the live calls act as the active account, and whoever reads drops an answer
    /// that arrives after an account switch.
    public init(studio: any StudioServicing, live: any LiveStudioServicing, accountID: String) {
        self.init(
            stats: { try await studio.channelStats(channelID: $0, period: $1, accountID: accountID) },
            days: { try await studio.channelDays(channelID: $0, period: $1, accountID: accountID) },
            top: { try await studio.topVideos(channelID: $0, period: $1, limit: $2, accountID: accountID) },
            latest: {
                try await studio.content(
                    channelID: $0, query: ContentQuery(status: .published, visibility: .public, sort: .newest, limit: 1),
                    cursor: nil, accountID: accountID
                ).items.first
            },
            streams: { try await live.liveStreams(channelID: $0) },
            liveState: { try await live.liveState(streamID: $0, channelID: $1) },
            art: { try await URLSession.shared.data(from: $0).0 })
    }
}
