import Foundation
import Observation

/// What the viewer did to their subscriptions, anywhere in the app: the Subscriptions page and All subscriptions follow it,
/// in every window. A change is told before the server answers, and once more when it has.
@MainActor @Observable
final class SubscriptionChanges {
    enum Change: Equatable {
        /// Asked to unsubscribe; the server has not answered yet.
        case leaving(String)
        case left(String)
        /// The unsubscribe did not go through.
        case stayed(String)
        case joined(String)
        /// The channel's page was opened.
        case visited(String)
        case visitedAll
    }

    static let shared = SubscriptionChanges()

    /// Oldest first. A page that has read up to an index goes on from there.
    private(set) var log: [Change] = []

    init() {}

    func tell(_ change: Change) { log.append(change) }

    /// Subscribes or unsubscribes with `send`, and tells both the start and the end of it.
    func changing<Result>(
        _ channelID: String, to subscribed: Bool, _ send: () async throws -> Result
    ) async throws -> Result {
        if !subscribed { tell(.leaving(channelID)) }
        do {
            let result = try await send()
            tell(subscribed ? .joined(channelID) : .left(channelID))
            return result
        } catch {
            if !subscribed { tell(.stayed(channelID)) }
            throw error
        }
    }
}

/// The changes one list has not followed yet, and the channels that are leaving it.
@MainActor
struct SubscriptionChangeReader {
    private let changes: SubscriptionChanges
    private var next: Int
    /// Hidden while the server is asked. Kept beside the list, so an answer that was already on its way cannot bring the
    /// channel back, and a refused unsubscribe puts it back in its place.
    private(set) var leaving: Set<String> = []

    init(_ changes: SubscriptionChanges) {
        self.changes = changes
        next = changes.log.count
    }

    mutating func read() -> [SubscriptionChanges.Change] {
        let new = Array(changes.log[next...])
        next = changes.log.count
        for change in new {
            switch change {
            case .leaving(let id): leaving.insert(id)
            case .left(let id), .stayed(let id), .joined(let id): leaving.remove(id)
            case .visited, .visitedAll: break
            }
        }
        return new
    }
}
