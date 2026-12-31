import AUNAccount
import AUNCoreBridge
import AUNPlayer
import Foundation
import Observation

/// A control the server can switch off (`feature_off`): it disappears and nothing is said.
public enum ViewerControl: Hashable, Sendable {
    case like, subscribe, bell, save, report, history, comments, community, chat, reminder
}

/// The signed-in viewer's actions on any screen: the services, the sign-in a guest is asked for first, and the one
/// notice that says why the server refused (an L10n key; never "something went wrong" when the server gave a code).
@MainActor @Observable
public final class ViewerActions {
    public let engagement: any EngagementServicing
    /// For the guidelines and contact links.
    public let environment: AppEnvironment
    public let library: any LibraryServicing
    public let videoComments: @Sendable (String) -> any CommentsServicing
    public let community: any CommunityServicing
    /// The channel's decisions on the viewer's own comments.
    @ObservationIgnored public let commentReviews: any CommentReviewWatching
    public let liveChat: any LiveChatWriting
    /// Community guidelines accepted per account (App Store 1.2), before a first comment or chat message.
    public let terms: any ViewerTermsStoring
    @ObservationIgnored public let termsSync: any ViewerTermsSyncing
    /// The L10n key of the last refusal, until dismissed.
    public var notice: String?
    public private(set) var hidden: Set<ViewerControl> = []
    @ObservationIgnored private let signedIn: @MainActor () -> Bool
    @ObservationIgnored private let signIn: @MainActor () async -> Void
    @ObservationIgnored private let sessionEnded: @MainActor () async -> Void
    @ObservationIgnored private let userID: @MainActor () -> String?

    @ObservationIgnored private var channel: @MainActor () -> StudioChannel? = { nil }
    @ObservationIgnored private var photo: @MainActor () -> URL? = { nil }
    @ObservationIgnored private var personal: @MainActor () -> String? = { nil }
    /// Who comments, likes and posts go out as: the acting channel's name, or the person's own name (nil if unnamed).
    public func actingName(_ language: AppLanguage) -> String? { channel()?.displayName(language) ?? personal() }
    public var isActingAsChannel: Bool { channel() != nil }
    public var authorPhoto: URL? { photo() }
    public var currentChannelID: String? { channel()?.id }
    public var identityKey: String? { currentChannelID ?? currentUserID.map { "user:\($0)" } }
    public func canManagePosts(in id: String) -> Bool {
        guard let actor = channel(), actor.id == id else { return false }
        return actor.can("post.manage")
    }

    public init(
        engagement: any EngagementServicing, library: any LibraryServicing,
        videoComments: @escaping @Sendable (String) -> any CommentsServicing = { FixtureCommentsService(parentID: $0) },
        community: any CommunityServicing = FixtureCommunityService(),
        commentReviews: any CommentReviewWatching = NoCommentReviews(),
        liveChat: any LiveChatWriting = FixtureLiveChatService(viewer: .fixtureViewer),
        terms: any ViewerTermsStoring = MemoryViewerTerms(), termsSync: any ViewerTermsSyncing = NoViewerTermsSync(),
        environment: AppEnvironment = .qa,
        isSignedIn: @escaping @MainActor () -> Bool, currentUserID: @escaping @MainActor () -> String? = { nil },
        signIn: @escaping @MainActor () async -> Void, sessionEnded: @escaping @MainActor () async -> Void = {}
    ) {
        self.engagement = engagement
        self.environment = environment
        self.library = library
        self.videoComments = videoComments
        self.community = community
        self.commentReviews = commentReviews
        self.liveChat = liveChat
        self.terms = terms
        self.termsSync = termsSync
        self.userID = currentUserID
        self.signedIn = isSignedIn
        self.signIn = signIn
        self.sessionEnded = sessionEnded
    }

    /// The app's viewer session: a guest's like, subscribe, save or report opens the same Auth sign-in as the header.
    /// Acceptances stay for this run only under fixtures, so every UI test and screenshot meets the guidelines once.
    public convenience init(core: CoreBridge, session: ViewerSession, defaults: UserDefaults = .standard) {
        let fixtures = defaults.bool(forKey: "AUNUseFixtures")
        self.init(
            engagement: core.engagement, library: core.library, videoComments: core.videoComments,
            community: core.community, commentReviews: core.commentReviews, liveChat: core.liveChat,
            terms: fixtures ? MemoryViewerTerms() : DefaultsViewerTerms(defaults: defaults),
            environment: core.environment,
            isSignedIn: { session.isSignedIn }, currentUserID: { session.account?.id },
            signIn: { await session.signIn() }, sessionEnded: { await session.sessionEnded() })
        channel = { session.actingChannel }
        photo = { session.actingChannel.map(\.avatarURL) ?? session.profilePhotoURL }
        personal = { session.personalName }
    }

    public var isSignedIn: Bool { signedIn() }

    /// The signed-in viewer's account id, which marks their own comments and chat messages.
    public var currentUserID: String? { signedIn() ? userID() : nil }

    /// Whether the signed-in viewer accepted the current guidelines.
    public var hasAcceptedTerms: Bool {
        guard let id = currentUserID else { return false }
        return terms.hasAccepted(accountID: id, version: ViewerTerms.currentVersion)
    }

    public func acceptTerms() {
        guard let id = currentUserID else { return }
        terms.accept(accountID: id, version: ViewerTerms.currentVersion)
        let sync = termsSync
        Task { await sync.accepted(accountID: id, version: ViewerTerms.currentVersion) }
    }

    public func isHidden(_ control: ViewerControl) -> Bool { hidden.contains(control) }

    /// True when the viewer is signed in, asking a guest to sign in first; false when they cancelled.
    public func ensureSignedIn() async -> Bool {
        if signedIn() { return true }
        await signIn()
        return signedIn()
    }

    /// Hides the control the server switched off, ends a session it refused, or says why the action failed.
    public func failed(_ error: any Error, _ control: ViewerControl) async {
        let core = error as? CoreError
        if core?.hidesEntryPoint == true {
            hidden.insert(control)
            return
        }
        switch core {
        case .signInRequired?:
            await sessionEnded()
        case .cancelled?:
            break
        default:
            notice = Self.notice(for: error)
        }
    }

    /// Optional reads have no notice, but can disable a control or invalidate its session.
    func failedRead(_ error: any Error, _ control: ViewerControl) async {
        guard let core = error as? CoreError, core.hidesEntryPoint || core == .signInRequired else { return }
        await failed(core, control)
    }

    /// The L10n key that explains a refusal.
    public nonisolated static func notice(for error: any Error) -> String {
        switch error as? CoreError {
        case .offline?: return "viewer.refusal.offline"
        case .refused(let refusal)?:
            switch refusal.code {
            case Refusal.banned: return "viewer.refusal.banned"
            case Refusal.accountPendingDeletion: return "viewer.refusal.pendingDeletion"
            case Refusal.rateLimited: return "viewer.refusal.rateLimited"
            case Refusal.watchLaterFull: return "viewer.refusal.watchLaterFull"
            case Refusal.playlistFull: return "viewer.refusal.playlistFull"
            case Refusal.notSubscribed: return "viewer.refusal.notSubscribed"
            case Refusal.alreadyReported: return "viewer.report.already"
            case Refusal.commentsDisabled: return "viewer.comments.off"
            case Refusal.liveChatTooLong, "too_long": return "viewer.refusal.tooLong"
            case Refusal.liveChatEmpty, "empty": return "viewer.refusal.empty"
            case Refusal.liveChatLink: return "viewer.chat.refusal.link"
            case Refusal.liveChatBlockedWord: return "viewer.chat.refusal.blockedWord"
            case Refusal.liveChatSubscribersOnly: return "viewer.chat.subscribersOnly"
            case Refusal.liveChatSlowMode: return "viewer.chat.refusal.slowMode"
            case Refusal.liveChatDuplicate: return "viewer.chat.refusal.duplicate"
            case Refusal.liveChatCannotBlock: return "viewer.chat.refusal.cannotBlock"
            default: return "viewer.refusal.failed"
            }
        case .conflict(let code, _)? where code == "already_voted": return "viewer.post.alreadyVoted"
        case .notFound?: return "viewer.refusal.gone"
        default: return "viewer.refusal.failed"
        }
    }
}

extension ViewerActions {
    /// Saves the watch as the web does (`HistoryCadence`): when playback starts, every 30 seconds of playback, and the last
    /// position when the page closes. Nothing is saved for a guest; the server skips a paused history.
    func recordHistory(of video: Video, on player: PlayerController) async {
        var cadence = HistoryCadence()
        var position = player.currentTime
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { break }
            position = player.currentTime
            if cadence.tick(time: position, isPlaying: player.isPlaying) {
                await saveWatch(video, at: position, duration: player.duration)
            }
        }
        // The page closed and the player stopped: the last save runs on its own, at the last position read.
        if cadence.leaves() {
            Task { [position] in await saveWatch(video, at: position, duration: video.durationSeconds ?? position) }
        }
    }

    private func saveWatch(_ video: Video, at position: Double, duration: Double) async {
        guard isSignedIn, !isHidden(.history) else { return }
        do {
            try await library.recordWatch(
                videoID: video.id, durationSeconds: video.durationSeconds ?? duration, progressSeconds: position)
        } catch {
            if (error as? CoreError)?.hidesEntryPoint == true { await failed(error, .history) }
            AUNLog.network.error("Watch history not saved: \(String(describing: error), privacy: .public)")
        }
    }
}
