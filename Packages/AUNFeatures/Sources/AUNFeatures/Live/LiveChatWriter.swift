import AUNCoreBridge
import Foundation
import Observation

/// The signed-in viewer's side of a live chat, with the web's rules: 500 characters, no links, slow mode and the
/// two-second gap between messages (a countdown, from the stream's setting and from the server's `retryAfter`),
/// subscribers-only chats, removing one's own message, the moderators' pin, remove, restore and block, and the
/// stream's reminder.
@MainActor @Observable
public final class LiveChatWriter {
    public let streamID: String
    public let channelID: String?
    public private(set) var state: LiveViewerState?
    public var draft = ""
    public private(set) var isSending = false
    /// No message before this moment.
    public private(set) var cooldownUntil: Date?
    /// Sent here and not yet in the chat the poll reads.
    public private(set) var sent: [LiveChatMessage] = []
    /// Removed here: gone at once, whatever the poll still has.
    public private(set) var removed: Set<String> = []
    /// A pin or unpin made here, until the poll catches up (`.some(nil)`: unpinned).
    public private(set) var pinOverride: LiveChatMessage??
    /// The reason the last message was refused (an L10n key), shown beside the composer.
    public var notice: String?
    /// The chat is for the channel's subscribers and the viewer is not one.
    public private(set) var needsSubscription = false
    public private(set) var held: [LiveChatMessage] = []
    public private(set) var isHidden = false
    @ObservationIgnored let actions: ViewerActions
    @ObservationIgnored private let now: () -> Date

    public init(streamID: String, channelID: String?, actions: ViewerActions, now: @escaping () -> Date = Date.init) {
        self.streamID = streamID
        self.channelID = channelID
        self.actions = actions
        self.now = now
    }

    /// Reads what the viewer may do here. A guest reads the reminder and may not post.
    public func load() async {
        do {
            let state = try await actions.liveChat.viewerState(streamID: streamID)
            self.state = state
            if actions.isSignedIn, state.subscribersOnly, !state.canModerate, let channelID {
                let subscription = try? await actions.engagement.subscription(channelID: channelID)
                needsSubscription = subscription?.isSubscribed != true
            } else {
                needsSubscription = false
            }
        } catch CoreError.featureOff {
            isHidden = true
        } catch {
            await actions.failed(error, .chat)
        }
    }

    public var canModerate: Bool { state?.canModerate ?? false }
    public var canPost: Bool { state?.canPost ?? false }
    public var slowModeSeconds: Int { state?.slowModeSeconds ?? 0 }

    /// Whole seconds until the next message may go, 0 when it may go now.
    public func secondsLeft(at date: Date? = nil) -> Int {
        guard let cooldownUntil else { return 0 }
        return max(0, Int(cooldownUntil.timeIntervalSince(date ?? now()).rounded(.up)))
    }

    /// The length the server counts, for the counter.
    public var length: Int { ViewerText.length(ViewerText.trimmed(draft)) }

    public var canSend: Bool {
        !isSending && !needsSubscription && canPost && length > 0 && length <= ViewerText.chatLimit && secondsLeft() == 0
    }

    /// Sends the draft. The message shows at once; the draft clears. A refusal keeps the draft and says why.
    @discardableResult
    public func send() async -> Bool {
        guard !isSending else { return false }
        let wait = secondsLeft()
        guard wait == 0 else {
            notice = slowModeSeconds > 0 ? "viewer.chat.refusal.slowMode" : "viewer.chat.refusal.tooFast"
            return false
        }
        isSending = true
        defer { isSending = false }
        do {
            let message = try await actions.liveChat.send(draft, streamID: streamID)
            sent.append(message)
            draft = ""
            notice = nil
            cooldownUntil = now().addingTimeInterval(TimeInterval(state?.gapSeconds ?? 2))
            return true
        } catch let error as CoreError {
            if let refusal = error.refusal {
                if let retry = refusal.retryAfter, retry > 0 {
                    cooldownUntil = now().addingTimeInterval(TimeInterval(retry))
                }
                if refusal.code == Refusal.liveChatSubscribersOnly { needsSubscription = true }
                if refusal.isAccountState || refusal.code == Refusal.rateLimited {
                    await actions.failed(error, .chat)
                } else {
                    notice = ViewerActions.notice(for: error)
                }
            } else {
                await actions.failed(error, .chat)
            }
            return false
        } catch {
            await actions.failed(error, .chat)
            return false
        }
    }

    /// Subscribes, for a subscribers-only chat.
    public func subscribe() async {
        guard let channelID, await actions.ensureSignedIn() else { return }
        do {
            let state = try await SubscriptionChanges.shared.changing(channelID, to: true) {
                try await actions.engagement.setSubscribed(true, channelID: channelID)
            }
            needsSubscription = !state.isSubscribed
            if !needsSubscription, notice == "viewer.chat.subscribersOnly" { notice = nil }
        } catch {
            await actions.failed(error, .subscribe)
        }
    }

    /// Whether the viewer wrote `message`.
    public func isMine(_ message: LiveChatMessage) -> Bool {
        guard let me = actions.currentUserID else { return false }
        return message.userID == me
    }

    /// A moderator's action, or the author removing their own message.
    public func moderate(_ action: LiveChatAction, _ message: LiveChatMessage) async {
        guard canModerate || (action == .remove && isMine(message)) else { return }
        do {
            try await actions.liveChat.moderate(action, messageID: message.id, streamID: streamID)
            switch action {
            case .remove:
                removed.insert(message.id)
                held.removeAll { $0.id == message.id }
            case .restore:
                removed.remove(message.id)
                held.removeAll { $0.id == message.id }
            case .pin: pinOverride = .some(message)
            case .unpin: pinOverride = .some(nil)
            case .blockAuthor:
                if let author = message.userID {
                    removed.formUnion(sent.filter { $0.userID == author }.map(\.id))
                    blockedAuthors.insert(author)
                }
            }
        } catch {
            notice = nil
            await actions.failed(error, .chat)
        }
    }

    /// Authors a moderator blocked here: their messages go at once.
    public private(set) var blockedAuthors: Set<String> = []

    public func loadHeld() async {
        guard canModerate else { return }
        do {
            held = try await actions.liveChat.held(streamID: streamID)
        } catch {
            await actions.failed(error, .chat)
        }
    }

    /// The poll read a new pinned message: it decides again.
    public func pinnedChanged() { pinOverride = nil }

    /// The chat as shown: the poll's messages and those sent here not yet in them, without what was removed here.
    public func merged(_ messages: [LiveChatMessage]) -> [LiveChatMessage] {
        let known = Set(messages.map(\.id))
        let all = messages + sent.filter { !known.contains($0.id) }
        return all.filter { !removed.contains($0.id) && !blockedAuthors.contains($0.userID ?? "") }
    }

    public func pinned(_ fromPoll: LiveChatMessage?) -> LiveChatMessage? {
        let pinned = pinOverride ?? fromPoll
        guard let pinned, !removed.contains(pinned.id) else { return nil }
        return pinned
    }

    // MARK: Reminder

    public var reminder: LiveViewerState.Reminder? { state?.reminder }

    public func toggleReminder() async {
        let wasSignedIn = actions.isSignedIn
        guard await actions.ensureSignedIn() else { return }
        if !wasSignedIn { await load() }
        guard let current = state?.reminder, current.enabled else { return }
        do {
            let reminder = try await actions.liveChat.setReminder(!current.isSet, streamID: streamID)
            state?.reminder = reminder
        } catch {
            await actions.failed(error, .reminder)
        }
    }
}
