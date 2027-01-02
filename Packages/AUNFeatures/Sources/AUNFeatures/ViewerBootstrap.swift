import AUNCoreBridge
import Foundation

public enum ViewerBootstrap {
    static var reviewDestination: String {
        guard UserDefaults.standard.bool(forKey: "AUNUseFixtures") else { return "home" }
        if reviewSearch { return "search" }
        return UserDefaults.standard.string(forKey: "AUNReviewDestination") ?? "home"
    }

    static var reviewSearch: Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: "AUNUseFixtures") && defaults.bool(forKey: "AUNReviewSearch")
    }

    /// `-AUNUseFixtures YES` selects hermetic data for UI tests; `-AUNFixturePlayable YES` makes its videos play a
    /// bundled clip (store screenshots), `-AUNFixtureLive YES` puts live streams on air. `auth`: the signed-in viewer
    /// (`ViewerSession.auth`); without it the apps run as a guest.
    public static func makeCore(
        defaults: UserDefaults = .standard, info: [String: Any]? = Bundle.main.infoDictionary,
        telemetry: any TelemetryServicing = NullTelemetryService.shared, auth: (any AuthSessionProviding)? = nil
    ) -> CoreBridge {
        if defaults.bool(forKey: "AUNUseFixtures") {
            let featuresOff = (defaults.string(forKey: "AUNFixtureFeaturesOff") ?? "").split(separator: ",")
            var bridge = CoreBridge.fixtures(
                playable: defaults.bool(forKey: "AUNFixturePlayable"), live: defaults.bool(forKey: "AUNFixtureLive"),
                language: AppLanguage.current(defaults: defaults),
                eventCalendarEnabled: defaults.bool(forKey: "AUNFixtureEvents"),
                signedIn: defaults.bool(forKey: "AUNFixtureSignedIn"),
                duplicateLibraryEnabled: !featuresOff.contains("duplicates"),
                additionalViewerPlaylist: defaults.bool(forKey: "AUNFixtureAdditionalPlaylist"), auth: auth)
            if let auth { bridge.auth = auth }
            bridge.ads = FixtureAdsService(.launched(defaults))
            if defaults.string(forKey: "AUNFixtureBlocks") == "late" { bridge.viewerBlocks = FixtureLateBlocks() }
            if defaults.bool(forKey: "AUNFixtureNotifications") { bridge.notifications = FixtureNotificationsService.viewer() }
            return bridge
        }
        var bridge = CoreBridge.temporaryNative(environment: .fromInfoDictionary(info), auth: auth ?? GuestAuthSession())
        bridge.telemetry = telemetry
        return bridge
    }
}

/// A screen the viewer can open.
public enum ViewerDestination: Hashable, Codable, Sendable {
    case video(String)
    case live(String)
    /// Every stream on air and coming.
    case liveList
    /// The signed-in viewer's history, Watch later, playlists, liked videos and subscriptions.
    case library
    /// A channel's page: its videos and community posts.
    case channel(String)
    /// The same page on its Posts tab.
    case channelPosts(String)
    /// One community post with its comments.
    case post(String)
    /// A Short in the player, in the list it was opened from.
    case short(ShortsQueue)
    /// Every Short, as tall cards.
    case shortsList
    /// Pages the phone's bar has no button for, or the larger screens' menu.
    case explore
    case search
    case subscriptions

    /// Where a card leads: a Short plays in the tall player, never on the normal page.
    init(_ video: Video) { self = video.isShort ? .short(ShortsQueue(video)) : .video(video.id) }

    var isShort: Bool { if case .short = self { true } else { false } }

    /// Opened at launch, for UI automation.
    public static func launch(_ defaults: UserDefaults = .standard) -> ViewerDestination? {
        if let id = defaults.string(forKey: "AUNOpenLive") { return .live(id) }
        if let id = defaults.string(forKey: "AUNOpenChannel") { return .channel(id) }
        if let id = defaults.string(forKey: "AUNOpenPost") { return .post(id) }
        if let id = defaults.string(forKey: "AUNOpenShort") { return .short(ShortsQueue(id: id)) }
        return defaults.string(forKey: "AUNOpenVideo").map { .video($0) }
    }
}

/// Universal links the viewer opens (videos host, `/{en,ar}/video/…`, `/shorts/…`, `/live/…`; AppLink). A video
/// opens its watch page, a Short the tall player, live streams and premieres theirs, a channel's short link (`/c/<id>`) its page, and a post's
/// link (`/post/<id>`, `/p/<id>`) the post; playlists and channel handles have no screen in this app yet, so the app opens
/// on Home.
public enum ViewerLinks {
    public static func destination(for url: URL) -> ViewerDestination? {
        guard let link = AppLink.parse(url) else { return nil }
        if case .live(let id) = link { return .live(id) }
        if case .channelID(let id) = link { return .channel(id) }
        if case .post(let id) = link { return .post(id) }
        if case .short(let id) = link { return .short(ShortsQueue(id: id)) }
        if let id = link.videoID { return .video(id) }
        AUNLog.network.info("Universal link without a viewer screen, opening Home")
        return nil
    }
}
