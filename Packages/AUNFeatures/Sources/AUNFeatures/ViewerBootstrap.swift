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
                language: AppLanguage(rawValue: defaults.string(forKey: "AUNLanguage") ?? "") ?? .en,
                eventCalendarEnabled: defaults.bool(forKey: "AUNFixtureEvents"),
                signedIn: defaults.bool(forKey: "AUNFixtureSignedIn"),
                duplicateLibraryEnabled: !featuresOff.contains("duplicates"),
                additionalViewerPlaylist: defaults.bool(forKey: "AUNFixtureAdditionalPlaylist"),
                islamic: defaults.bool(forKey: "AUNFixtureIslamic"), auth: auth)
            if let auth { bridge.auth = auth }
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
    /// Settings → Islamic features (spec E21 §4).
    case islamicSettings
    /// Today's prayer times, the Hijri date and the Qibla.
    case prayerTimes
    /// A channel's page: its videos and community posts.
    case channel(String)

    /// Opened at launch, for UI automation.
    public static func launch(_ defaults: UserDefaults = .standard) -> ViewerDestination? {
        if let id = defaults.string(forKey: "AUNOpenLive") { return .live(id) }
        switch defaults.string(forKey: "AUNOpenIslamic") {
        case "settings": return .islamicSettings
        case "prayer": return .prayerTimes
        default: break
        }
        if let id = defaults.string(forKey: "AUNOpenChannel") { return .channel(id) }
        return defaults.string(forKey: "AUNOpenVideo").map { .video($0) }
    }
}

/// Universal links the viewer opens (videos host, `/{en,ar}/video/…`, `/shorts/…`, `/live/…`; AppLink). Videos and Shorts
/// open their watch page, live streams and premieres theirs, and a channel's short link (`/c/<id>`) its page; playlists,
/// posts and channel handles have no screen in this app yet, so the app opens on Home.
public enum ViewerLinks {
    public static func destination(for url: URL) -> ViewerDestination? {
        guard let link = AppLink.parse(url) else { return nil }
        if case .live(let id) = link { return .live(id) }
        if case .channelID(let id) = link { return .channel(id) }
        if let id = link.videoID { return .video(id) }
        AUNLog.network.info("Universal link without a viewer screen, opening Home")
        return nil
    }
}
