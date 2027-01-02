import Foundation

public enum CoreError: Error, Equatable, Sendable {
    case http(status: Int)
    case decoding
    case signInRequired
    case notFound
    case upload(String)
    case forbidden
    case offline
    case cancelled
    /// The server refused the input; the message is safe to show.
    case invalid(String)
    /// The server refused because of a plan, a creator tier or the account's state; see `Refusal`.
    case refused(Refusal)
    /// 409 with the server's `error` code (`too_late`, `draft_exists`, `draft_conflict`…) and, for `files_missing`,
    /// the paths it lists.
    case conflict(String, missing: [String] = [])
    /// 404 `feature_off`: the feature is switched off, not configured or not in the tier. Hide what asked, say nothing.
    case featureOff

    /// Off, not configured or not in the person's tier (`feature_off`, 402, `upgrade_required`, `uploads_by_invitation`):
    /// the entry point disappears and no text is shown (owner rule 2026-11-16).
    public var hidesEntryPoint: Bool {
        switch self {
        case .featureOff: true
        case .http(let status): status == 402
        case .refused(let refusal): refusal.hidesEntryPoint
        default: false
        }
    }

    /// The refusal, when the server refused with a code. Retrying it changes nothing.
    public var refusal: Refusal? {
        if case .refused(let refusal) = self { return refusal }
        return nil
    }
}

/// A refusal the server explains with a `code` (`402`, `403`, `410` or `429` with a JSON body), so the app can say why
/// instead of "something went wrong". `message` is the server's own text when it is meant for people (a plan's
/// `message`); apps show their localized text for every other code.
public struct Refusal: Equatable, Sendable {
    public var code: String
    public var message: String?
    /// Seconds, for `upload_limit`.
    public var retryAfter: Int?
    /// The plan entitlement that refused it, for `upgrade_required`.
    public var entitlement: String?
    /// Latest Creator Terms version returned on 409 `terms_version_changed`.
    public var currentVersion: String?

    public init(
        code: String, message: String? = nil, retryAfter: Int? = nil, entitlement: String? = nil,
        currentVersion: String? = nil
    ) {
        self.code = code
        self.message = message
        self.retryAfter = retryAfter
        self.entitlement = entitlement
        self.currentVersion = currentVersion
    }

    /// No creator tier: no uploads and no channel creation (403).
    public static let uploadsByInvitation = "uploads_by_invitation"
    /// The tier's channel limit is reached (403).
    public static let channelLimit = "channel_limit"
    /// The tier's hourly or daily upload limit is reached (429, `retryAfter`).
    public static let uploadLimit = "upload_limit"
    /// The plan does not include this (402, `entitlement`, `message`).
    public static let upgradeRequired = "upgrade_required"
    /// An admin ran "Delete videos data": reads work, writes are refused until it is restored (403).
    public static let accountPendingDeletion = "videos_account_pending_deletion"
    /// An admin banned the account on videos: reads work, writes are refused (403).
    public static let banned = "videos_banned"
    /// Dislikes were removed from the product (410).
    public static let dislikesDisabled = "dislikes_disabled"
    /// The creator has not accepted the current Creator Terms & Community Guidelines (403).
    public static let termsRequired = "terms_required"
    /// The Creator Terms version changed before acceptance was recorded (409, `currentVersion`).
    public static let termsVersionChanged = "terms_version_changed"
    /// This month's live streaming hours are used (402).
    public static let liveHoursUsed = "live_hours_used"
    /// The most streams at once are already on air (403).
    public static let liveConcurrentLimit = "live_concurrent_limit"
    /// Live streaming is not in the channel owner's creator tier (403).
    public static let liveNotInTier = "live_not_in_tier"
    /// A moderator removed the stream (403).
    public static let liveStreamRemoved = "live_stream_removed"

    /// A gated API's answer while its feature is off for the caller (404, no message); see `CoreError.featureOff`.
    public static let featureOff = "feature_off"

    public static let known: Set<String> = [
        uploadsByInvitation, channelLimit, uploadLimit, upgradeRequired, accountPendingDeletion, banned, dislikesDisabled,
        termsRequired, termsVersionChanged, liveHoursUsed, liveConcurrentLimit, liveNotInTier, liveStreamRemoved,
        liveChatTooLong, liveChatEmpty, liveChatLink, liveChatBlockedWord, liveChatSubscribersOnly, liveChatSlowMode,
        liveChatDuplicate, liveChatCannotBlock,
    ]

    /// The refusal in an error body, if it carries a known code (in `code`, or in `error` as `upgrade_required` does).
    public static func parse(_ data: Data) -> Refusal? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let candidates = [object["code"], object["error"]].compactMap { $0 as? String }
        guard let code = candidates.first(where: known.contains) else { return nil }
        let message = (object["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentVersion = (object["currentVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Refusal(
            code: code, message: message?.isEmpty == false ? message : nil,
            retryAfter: (object["retryAfter"] as? NSNumber)?.intValue, entitlement: object["entitlement"] as? String,
            currentVersion: currentVersion?.isEmpty == false ? currentVersion : nil)
    }

    /// A tier or plan refusal: nothing to say, the entry point is hidden.
    public var hidesEntryPoint: Bool {
        [Self.upgradeRequired, Self.uploadsByInvitation, Self.liveNotInTier].contains(code)
    }

    /// Writes are refused for the whole account until an admin acts; stop retrying and say so once.
    public var isAccountState: Bool { code == Self.accountPendingDeletion || code == Self.banned }
}

/// Read access to the public catalog. `aun-api` replaces the native implementation.
public protocol CatalogServicing: Sendable {
    func homeRails(limit: Int) async throws -> [HomeRail]
    func video(id: String) async throws -> Video
    func subtitles(videoID: String) async throws -> [SubtitleTrack]
    func chapters(videoID: String) async throws -> [Chapter]
    func subtitleText(url: URL) async throws -> String
}

public protocol RankedHomeServing: Sendable {
    func rankedHome(language: AppLanguage, limit: Int) async throws -> [HomeRail]
}

/// Sign-in state. `aun-auth` (OAuth 2 + PKCE, device flow) replaces `GuestAuthSession`.
public struct ViewerCredentials: Sendable {
    public let token: String?
    public let channelID: String?
}

public protocol AuthSessionProviding: Sendable {
    func viewerCredentials() async throws -> ViewerCredentials
    func accessToken() async throws -> String?
    /// The signed-in viewer's account id (`properties.id`), or nil when signed out.
    func currentUserID() async throws -> String?
    /// Whether nobody is signed in, or someone is and there is no token to send now (`Ads.swift`).
    func standing() async -> ViewerStanding
}

extension AuthSessionProviding {
    public func viewerCredentials() async throws -> ViewerCredentials {
        try await ViewerCredentials(token: accessToken(), channelID: nil)
    }

    public func currentUserID() async throws -> String? {
        guard let token = try await accessToken(), !token.isEmpty else { return nil }
        return DeletionToken.accountID(of: token)
    }
}

public struct GuestAuthSession: AuthSessionProviding {
    public init() {}
    public func accessToken() async throws -> String? { nil }
}

/// The services an app needs. Features only see these protocols.
public struct CoreBridge: Sendable {
    public var environment: AppEnvironment
    public var catalog: any CatalogServicing
    public var live: any LiveServicing
    public var auth: any AuthSessionProviding
    public var uploads: any UploadEngine
    public var siteTheme: any SiteThemeServicing
    public var telemetry: any TelemetryServicing
    public var offlineDownloads: any OfflineDownloadsServicing
    public var subscriptions: (any SubscriptionFeedServing)?
    public var notifications: any NotificationsServicing
    public var events: any EventsServicing
    public var appPush: any AppPushRegistering
    /// Likes, subscriptions, bells and reports of the signed-in viewer.
    public var engagement: any EngagementServicing
    /// Playlists, Watch later, history, liked videos and subscriptions of the signed-in viewer.
    public var library: any LibraryServicing
    /// A video's comments: read by anyone, written by the signed-in viewer.
    public var videoComments: @Sendable (String) -> any CommentsServicing
    /// The channel's decisions on the signed-in viewer's own comments, as they are made.
    public var commentReviews: any CommentReviewWatching = NoCommentReviews()
    /// Channel pages: their videos and community posts, post likes, poll votes and post comments.
    public var community: any CommunityServicing
    /// Writing in live chats, moderating them and stream reminders.
    public var liveChat: any LiveChatWriting
    /// The account's blocked channels and people; without it blocks stay on the device.
    public var viewerBlocks: (any ViewerBlocksServing)?
    /// Our own ads, in the viewer apps with a card for them.
    public var ads: (any AdsServicing)?
    public var duplicates: (any DuplicateServicing)?
    public var duplicateLibrary: (any ViewerDuplicateLibraryServicing)?

    public init(
        environment: AppEnvironment, catalog: any CatalogServicing, live: any LiveServicing, auth: any AuthSessionProviding,
        uploads: any UploadEngine, siteTheme: any SiteThemeServicing,
        telemetry: any TelemetryServicing = NullTelemetryService.shared,
        offlineDownloads: any OfflineDownloadsServicing = NoopOfflineDownloadsService(),
        notifications: any NotificationsServicing = FixtureNotificationsService(initiallySeen: true),
        events: any EventsServicing = FixtureEventsService(eventCalendarEnabled: false),
        appPush: any AppPushRegistering = NoopAppPushService(),
        engagement: (any EngagementServicing)? = nil, library: (any LibraryServicing)? = nil,
        videoComments: (@Sendable (String) -> any CommentsServicing)? = nil, community: (any CommunityServicing)? = nil,
        liveChat: (any LiveChatWriting)? = nil
    ) {
        let viewer = FixtureViewerService(seeded: false)
        self.engagement = engagement ?? viewer
        self.library = library ?? viewer
        let registry = FixtureCommentsRegistry()
        self.videoComments = videoComments ?? { registry.service(for: $0) }
        self.community = community ?? FixtureCommunityService(registry: registry)
        self.liveChat = liveChat ?? FixtureLiveChatService(viewer: .fixtureViewer)
        self.environment = environment
        self.catalog = catalog
        self.live = live
        self.auth = auth
        self.uploads = uploads
        self.siteTheme = siteTheme
        self.telemetry = telemetry
        self.offlineDownloads = offlineDownloads
        self.notifications = notifications
        self.events = events
        self.appPush = appPush
    }

    /// Interim implementation in Swift. The Rust XCFramework replaces this one factory.
    /// `auth`: the signed-in viewer (`AccountAuthSession`); a guest without one.
    public static func temporaryNative(
        environment: AppEnvironment, auth: any AuthSessionProviding = GuestAuthSession(), session: URLSession = .shared
    ) -> CoreBridge {
        var bridge = CoreBridge(
            environment: environment,
            catalog: NativeCatalogService(baseURL: environment.apiBaseURL, session: session, auth: auth),
            live: NativeLiveService(baseURL: environment.apiBaseURL, session: session, auth: auth),
            auth: auth,
            uploads: NativeTUSUploadEngine(session: session),
            siteTheme: NativeSiteThemeService(adminAPIBaseURL: environment.adminAPIBaseURL, session: session),
            offlineDownloads: NativeOfflineDownloadsService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            notifications: NativeNotificationsService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            events: NativeEventsService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            appPush: NativeAppPushService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            engagement: NativeEngagementService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            library: NativeLibraryService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            videoComments: {
                NativeVideoCommentsService(videoID: $0, baseURL: environment.apiBaseURL, auth: auth, session: session)
            },
            community: NativeCommunityService(baseURL: environment.apiBaseURL, auth: auth, session: session),
            liveChat: NativeLiveChatService(baseURL: environment.apiBaseURL, auth: auth, session: session)
        )
        bridge.commentReviews = NativeCommentReviews(url: environment.realtimeURL, auth: auth, session: session)
        bridge.subscriptions = NativeSubscriptionFeed(baseURL: environment.apiBaseURL, auth: auth, session: session)
        bridge.ads = NativeAdsService(baseURL: environment.apiBaseURL, auth: auth, session: session)
        bridge.viewerBlocks = NativeViewerBlocks(baseURL: environment.apiBaseURL, auth: auth, session: session)
        return bridge
    }

    /// Hermetic bridge for UI tests, snapshots and previews. The site theme is the one given, Fawanees by default;
    /// `playable` streams a bundled clip (store screenshots); without `live` nothing is on air and its switches are off.
    public static func fixtures(
        siteTheme: String = "fawanees", playable: Bool = false, live: Bool = false, language: AppLanguage = .en,
        eventCalendarEnabled: Bool = false, signedIn: Bool = false, duplicateLibraryEnabled: Bool = false,
        additionalViewerPlaylist: Bool = false, auth: (any AuthSessionProviding)? = nil
    ) -> CoreBridge {
        let viewer = FixtureViewerService(additionalPlaylist: additionalViewerPlaylist)
        let comments = FixtureCommentsRegistry(language: language, auth: auth)
        let slowMode = UserDefaults.standard.integer(forKey: "AUNFixtureSlowMode")
        let moderator = UserDefaults.standard.bool(forKey: "AUNFixtureModerator")
        var bridge = CoreBridge(
            environment: .qa, catalog: FixtureCatalogService(playable: playable),
            live: FixtureLiveService(isOff: !live, playable: playable, language: language), auth: GuestAuthSession(),
            uploads: NativeTUSUploadEngine(session: .shared), siteTheme: FixedSiteThemeService(siteTheme),
            notifications: FixtureNotificationsService(initiallySeen: true),
            events: FixtureEventsService(eventCalendarEnabled: eventCalendarEnabled),
            appPush: NoopAppPushService(), engagement: viewer, library: viewer,
            videoComments: { comments.service(for: $0) },
            community: FixtureCommunityService(language: language, registry: comments),
            liveChat: FixtureLiveChatService(viewer: .fixtureViewer, slowMode: slowMode, moderator: moderator))
        bridge.subscriptions = FixtureSubscriptionFeed()
        if signedIn { bridge.auth = FixtureDuplicateViewer() }
        bridge.duplicates = FixtureDuplicates()
        bridge.duplicateLibrary = FixtureDuplicateLibrary(enabled: duplicateLibraryEnabled)
        return bridge
    }

    /// Fetches feature-gated library collections only when the app has a signed-in viewer session.
    public func loadDuplicateLibrary() async throws -> [DuplicateLibraryCollection] {
        guard let duplicateLibrary, duplicates != nil,
            let token = try await auth.accessToken(), !token.isEmpty
        else { return [] }
        return try await duplicateLibrary.collections()
    }
}

private struct FixtureDuplicateViewer: AuthSessionProviding {
    func accessToken() async throws -> String? { "fixture" }
    func currentUserID() async throws -> String? { "fixture-viewer" }
}

private struct FixtureDuplicateLibrary: ViewerDuplicateLibraryServicing {
    let enabled: Bool

    func collections() async throws -> [DuplicateLibraryCollection] {
        guard enabled else { return [] }
        let favorites = LocalizedText(en: "Favorites", ar: "المفضّلة")
        let more = FixtureLongPages.isOn ? (2...12).map { "favorites-\($0)" } : []
        return [DuplicateLibraryCollection(id: .watchLater, title: nil)]
            + (["favorites"] + more).map { DuplicateLibraryCollection(id: .personal($0), title: favorites) }
    }
}
