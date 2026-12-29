import AUNCoreBridge
import AUNDesign
import Observation

/// The channels of one item, each with its own subscription. No single action subscribes to two channels: the item's
/// button only opens the list.
@MainActor
@Observable
final class CreditedChannelsModel {
    enum Failure { case failed, signIn }

    private(set) var channels: [CreditedChannel]
    private(set) var busy: Set<String> = []
    var failure: Failure?
    /// "Channels in this video" is open.
    var isListOpen = false
    /// Made for kids: names and pictures only.
    let namesOnly: Bool

    @ObservationIgnored private let item: CreditedItem
    @ObservationIgnored private let service: (any ViewerCollectionsServing)?
    /// Counts the viewer's own changes, so an answer read before one can't undo it.
    @ObservationIgnored private var changes: [String: Int] = [:]

    init(
        channels: [CreditedChannel], item: CreditedItem, namesOnly: Bool, service: (any ViewerCollectionsServing)?
    ) {
        self.channels = channels
        self.item = item
        self.namesOnly = namesOnly
        self.service = service
    }

    /// Whether the viewer follows every channel here but their own. Some of them is not enough.
    func followsAll(own: (CreditedChannel) -> Bool) -> Bool {
        let others = channels.filter { !$0.id.isEmpty && !own($0) }
        return !others.isEmpty && others.allSatisfy { $0.isSubscribed == true }
    }

    /// The counts and the viewer's subscriptions: the collaborators' come with the item, the rest one by one.
    func load() async {
        guard !namesOnly, let service else { return }
        let started = changes
        if let credited = try? await service.collaborators(of: item) {
            for channel in credited {
                update(channel.id, unless: started) {
                    $0.subscribers = channel.subscriberCount ?? $0.subscribers
                    $0.isSubscribed = channel.isSubscribed
                }
            }
        }
        for channel in channels where !channel.id.isEmpty && (channel.isSubscribed == nil || channel.subscribers == nil) {
            guard !Task.isCancelled else { return }
            guard let answer = try? await service.channelSubscription(id: channel.id) else { continue }
            update(channel.id, unless: started) { $0.take(answer) }
        }
    }

    /// Another account, or none: nothing known about the last one stays.
    func reload() async {
        for index in channels.indices { channels[index].isSubscribed = nil }
        await load()
    }

    /// Subscribes to one channel, or ends it. `signIn` is asked when the server wants an account.
    func toggle(_ id: String, signIn: (() -> Void)?) async {
        guard let service, !namesOnly, !busy.contains(id), let channel = channels.first(where: { $0.id == id }) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        changes[id, default: 0] += 1
        do {
            let subscribed: Bool
            if let known = channel.isSubscribed {
                subscribed = known
            } else {
                subscribed = try await service.channelSubscription(id: id).isSubscribed
            }
            let answer = try await service.setChannelSubscription(id: id, subscribed: !subscribed)
            update(id) { $0.take(answer) }
        } catch CoreError.signInRequired {
            if let signIn { signIn() } else { failure = .signIn }
        } catch {
            if let answer = try? await service.channelSubscription(id: id) { update(id) { $0.take(answer) } }
            failure = .failed
        }
    }

    private func update(_ id: String, unless started: [String: Int]? = nil, _ change: (inout CreditedChannel) -> Void) {
        if let started, started[id] != changes[id] { return }
        guard let index = channels.firstIndex(where: { $0.id == id }) else { return }
        change(&channels[index])
    }
}

extension CreditedChannel {
    fileprivate mutating func take(_ answer: ViewerChannelSubscription) {
        isSubscribed = answer.isSubscribed
        subscribers = answer.subscriberCount
    }
}
