import Foundation

/// The codes the videos API refuses a signed-in viewer's action with (`{success:false, code, retryAfter?}`), so screens
/// say why instead of "something went wrong".
extension Refusal {
    /// Too many actions in a minute (429, `retryAfter` seconds).
    public static let rateLimited = "rate_limited"
    /// Watch later holds 5,000 videos at most (409).
    public static let watchLaterFull = "watch_later_full"
    /// A playlist holds 1,000 videos at most.
    public static let playlistFull = "playlist_full"
    /// The bell of a channel the viewer does not subscribe to (409).
    public static let notSubscribed = "not_subscribed"
    /// The same viewer reported the same thing before (409).
    public static let alreadyReported = "already_reported"
    /// The creator turned comments off (403).
    public static let commentsDisabled = "comments_disabled"
    public static let liveChatTooLong = "live_chat_too_long"
    public static let liveChatEmpty = "live_chat_empty"
    public static let liveChatLink = "live_chat_link"
    public static let liveChatBlockedWord = "live_chat_blocked_word"
    public static let liveChatSubscribersOnly = "live_chat_subscribers_only"
    /// Slow mode: wait `retryAfter` seconds (429).
    public static let liveChatSlowMode = "live_chat_slow_mode"
    /// The same message within 30 seconds (429).
    public static let liveChatDuplicate = "live_chat_duplicate"
    /// A channel's team member cannot be blocked from its chat (409).
    public static let liveChatCannotBlock = "live_chat_cannot_block"

    /// `-AUNFixtureTooOften YES`: the sample comments and posts refuse every new text, as the server does after too many.
    static func fixtureTooOften() throws {
        guard UserDefaults.standard.bool(forKey: "AUNFixtureTooOften") else { return }
        throw CoreError.refused(Refusal(code: rateLimited, retryAfter: 30))
    }

    /// Every viewer code with its own text in the apps.
    public static let viewerCodes: Set<String> = [
        accountPendingDeletion, banned, rateLimited, watchLaterFull, playlistFull, notSubscribed, alreadyReported,
        commentsDisabled, liveChatTooLong, liveChatEmpty, liveChatLink, liveChatBlockedWord, liveChatSubscribersOnly,
        liveChatSlowMode, liveChatDuplicate, liveChatCannotBlock,
    ]
}
