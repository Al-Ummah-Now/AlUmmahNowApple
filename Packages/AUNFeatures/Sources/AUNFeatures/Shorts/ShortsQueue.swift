import AUNCoreBridge
import Foundation

/// The list a Short was opened from and its place there. The player starts at it, goes back through the ones before it and
/// on through the ones after it.
public struct ShortsQueue: Hashable, Codable, Sendable {
    public struct Entry: Hashable, Codable, Sendable {
        public let id: String
        /// To leave out a channel the viewer blocks later.
        public var channelID: String?
        public var channelName: String?
    }

    /// What follows the entries.
    public enum Source: Hashable, Codable, Sendable {
        /// The entries are the newest Shorts themselves: on after the last one.
        case newest
        /// A playlist: when it ends, the Shorts after the opened one.
        case list
        /// A channel's Shorts: first the rest of them, then all Shorts from the newest.
        case channel(id: String, rest: ChannelRest)
    }

    /// The channel's Shorts after the entries.
    public enum ChannelRest: Hashable, Codable, Sendable {
        /// The entries are only some of them: the channel's list is read from its start, without the ones already here.
        case unread
        case from(String)
        case none

        /// After a page of the channel's list that names `next`.
        init(after next: String?) { self = next.flatMap { $0.isEmpty ? nil : .from($0) } ?? .none }
    }

    public let entries: [Entry]
    public let index: Int
    public let source: Source

    /// `videos` from the one at `index`; nil when there is none there.
    public init?(_ videos: [Video], openedID: String, source: Source = .newest) {
        guard let index = videos.firstIndex(where: { $0.id == openedID }) else { return nil }
        entries = videos.map { Entry(id: $0.id, channelID: $0.channelID, channelName: $0.channelName) }
        self.index = index
        self.source = source
    }

    /// One Short on its own; the ones after it follow.
    public init(id: String) {
        entries = [Entry(id: id)]
        index = 0
        source = .newest
    }

    public init(_ video: Video) {
        entries = [Entry(id: video.id, channelID: video.channelID, channelName: video.channelName)]
        index = 0
        source = .newest
    }

    var videos: [Video] {
        entries.map { Video(id: $0.id, title: "", channelID: $0.channelID, channelName: $0.channelName) }
    }
}

extension Optional<OpenViewerDestination> {
    /// A card was opened: a Short in the tall player, any other video on its page.
    func callAsFunction(_ video: Video, video openVideo: (String) -> Void) {
        if video.isShort, let self { self(.short(ShortsQueue(video))) } else { openVideo(video.id) }
    }
}
