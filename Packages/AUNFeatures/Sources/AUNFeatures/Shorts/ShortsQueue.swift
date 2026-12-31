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

    public let entries: [Entry]
    public let index: Int

    /// `videos` from the one at `index`; nil when there is none there.
    public init?(_ videos: [Video], openedID: String) {
        guard let index = videos.firstIndex(where: { $0.id == openedID }) else { return nil }
        entries = videos.map { Entry(id: $0.id, channelID: $0.channelID, channelName: $0.channelName) }
        self.index = index
    }

    /// One Short on its own; the newest follow it.
    public init(id: String) {
        entries = [Entry(id: id)]
        index = 0
    }

    var videos: [Video] {
        entries.map { Video(id: $0.id, title: "", channelID: $0.channelID, channelName: $0.channelName) }
    }
}
