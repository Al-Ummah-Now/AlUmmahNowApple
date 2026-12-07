import Foundation

/// A universal link on the videos host or `alummahnow.link` short-link host (Epic 22, `Apple#31` & `E22-D8`):
///
/// - videos host (`videos.[qa.|stage.]alummahnow.net`): `/app/auth/callback`, `/{en,ar}/{video,shorts,live,playlist,post,channels}/…`,
///   `/{en,ar}/@handle…`, `/app/studio/…`, `/{en,ar}/studio/…`
/// - short-link host (`[qa.|stage.]alummahnow.link`): `/v/<id>`, `/s/<id>`, `/e/<id>`, `/@<handle>`, `/c/<id>`, `/p/<id>`, `/l/<id>`
public enum AppLink: Equatable, Sendable {
    case video(id: String)
    case short(id: String)
    case live(id: String)
    case playlist(id: String)
    case post(id: String)
    case channel(handle: String)
    case channelID(id: String)
    case studio(StudioLink)
    /// The viewer's OAuth redirect on the web host; the whole URL carries the code and state.
    case authCallback(URL)

    /// The hosts links are accepted from: production, QA and stage videos sites.
    public static let hosts: Set<String> = [
        "videos.alummahnow.net", "videos.qa.alummahnow.net", "videos.stage.alummahnow.net",
    ]

    /// The short-link hosts (`alummahnow.link`) accepted for Universal Links and App Clips.
    public static let shortLinkHosts: Set<String> = [
        "alummahnow.link", "qa.alummahnow.link", "stage.alummahnow.link",
    ]

    /// The link for a URL the system handed the app, or nil when it is not one of ours.
    public static func parse(
        _ url: URL, hosts: Set<String> = AppLink.hosts, shortHosts: Set<String> = AppLink.shortLinkHosts
    ) -> AppLink? {
        parseInvocation(url, hosts: hosts, shortHosts: shortHosts)?.link
    }

    /// Parses a link together with optional playback query parameters (`?t=`, `?list=`, `?index=`, `?lang=`).
    public static func parseInvocation(
        _ url: URL, hosts: Set<String> = AppLink.hosts, shortHosts: Set<String> = AppLink.shortLinkHosts
    ) -> AppLinkInvocation? {
        guard url.scheme?.lowercased() == "https",
            url.user == nil, url.password == nil,
            let host = url.host()?.lowercased(),
            url.absoluteString.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F })
        else {
            return nil
        }
        let rawSegments = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "")
            .split(separator: "/", omittingEmptySubsequences: true)
        let hasUnsafeSegment = rawSegments.contains { segment in
            let lower = segment.lowercased()
            return lower == "." || lower == ".." || lower.contains("%2e") || lower.contains("%2f") || lower.contains("%5c")
        }
        guard !hasUnsafeSegment else { return nil }

        let query = Self.queryItems(of: url)
        if shortHosts.contains(host) {
            guard let link = parseShortPath(url) else { return nil }
            return AppLinkInvocation(link: link, query: query, language: query["lang"])
        }
        guard hosts.contains(host) else { return nil }
        guard let (link, pathLang) = parseWebPath(url) else { return nil }
        return AppLinkInvocation(link: link, query: query, language: pathLang ?? query["lang"])
    }

    private static func parseShortPath(_ url: URL) -> AppLink? {
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let head = parts.first else { return nil }
        if head.hasPrefix("@") {
            let handle = String(head.dropFirst())
            return parts.count == 1 && ShortLinks.isValidHandle(handle) ? .channel(handle: handle) : nil
        }
        guard parts.count == 2, ShortLinks.isValidID(parts[1]) else { return nil }
        let id = parts[1]
        switch head {
        case "v": return .video(id: id)
        case "s": return .short(id: id)
        case "e": return .live(id: id)
        case "c": return .channelID(id: id)
        case "p": return .post(id: id)
        case "l": return .playlist(id: id)
        default: return nil
        }
    }

    private static func parseWebPath(_ url: URL) -> (AppLink, String?)? {
        var parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        if parts.first == "app" {
            switch parts.dropFirst().first {
            case "auth" where parts.count == 3 && parts[2] == "callback": return (.authCallback(url), nil)
            case "studio":
                guard let studio = StudioLink.validated(Array(parts.dropFirst(2))) else { return nil }
                return (.studio(studio), nil)
            default: return nil
            }
        }
        var pathLang: String?
        if let first = parts.first, ["en", "ar"].contains(first) {
            pathLang = first
            parts.removeFirst()
        }
        guard let head = parts.first else { return nil }
        if head.hasPrefix("@") {
            let handle = String(head.dropFirst())
            return SafeInput.isSafePathSegment(handle) ? (.channel(handle: handle), pathLang) : nil
        }
        if head == "studio" {
            guard let studio = StudioLink.validated(Array(parts.dropFirst())) else { return nil }
            return (.studio(studio), pathLang)
        }
        guard parts.count >= 2, SafeInput.isSafePathSegment(parts[1]) else { return nil }
        let id = parts[1]
        switch head {
        case "video": return (.video(id: id), pathLang)
        case "shorts": return (.short(id: id), pathLang)
        case "live": return (.live(id: id), pathLang)
        case "playlist": return (.playlist(id: id), pathLang)
        case "post": return (.post(id: id), pathLang)
        case "channels": return (.channelID(id: id), pathLang)
        default: return nil
        }
    }

    private static func queryItems(of url: URL) -> [String: String] {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return [:] }
        var result: [String: String] = [:]
        for item in items {
            if let value = item.value, !value.isEmpty { result[item.name] = value }
        }
        return result
    }

    /// The watch page's video for links that open one (videos and Shorts).
    public var videoID: String? {
        switch self {
        case .video(let id), .short(let id): id
        default: nil
        }
    }
}

/// Parsed Universal Link or App Clip invocation with optional playback parameters (`?t=`, `?list=`, `?index=`, `?lang=`).
public struct AppLinkInvocation: Equatable, Sendable {
    public var link: AppLink
    public var startSeconds: Int?
    public var playlistID: String?
    public var playlistIndex: Int?
    public var language: String?

    public init(link: AppLink, query: [String: String] = [:], language: String? = nil) {
        self.link = link
        if let rawTime = query["t"], let secs = Int(rawTime), secs > 0, secs <= 86400 {
            self.startSeconds = secs
        }
        if let list = query["list"], ShortLinks.isValidID(list) {
            self.playlistID = list
            if let rawIdx = query["index"], let idx = Int(rawIdx), idx >= 0, idx < 10_000 {
                self.playlistIndex = idx
            }
        }
        let lower = language?.lowercased()
        self.language = (lower == "en" || lower == "ar") ? lower : nil
    }
}

/// Where a web Studio address points, mapped to the native Studio's sections. The web routes are
/// `/studio`, `/studio/<channelId>[/dashboard|/analytics|/content/…|/site|…]` and `/studio/video/<videoId>/<action>`.
public struct StudioLink: Equatable, Sendable {
    public enum Section: String, Sendable {
        case home, content, deleted, analytics
    }

    /// The channel in the address, when it names one.
    public var channelID: String?
    public var section: Section

    public init(channelID: String? = nil, section: Section) {
        self.channelID = channelID
        self.section = section
    }

    static func validated(_ parts: [String]) -> StudioLink? {
        let link = StudioLink(parts)
        if let channelID = link.channelID, !SafeInput.isSafePathSegment(channelID) { return nil }
        return link
    }

    init(_ parts: [String]) {
        guard let first = parts.first else {
            self.init(section: .home)
            return
        }
        switch first {
        case "go": self.init(section: .home)
        case "video":
            // `/studio/video/<id>/analytics` opens the stats; edit and the other actions open Content.
            self.init(section: parts.count >= 3 && parts[2] == "analytics" ? .analytics : .content)
        default:
            let rest = Array(parts.dropFirst())
            self.init(channelID: first, section: Self.section(rest))
        }
    }

    private static func section(_ rest: [String]) -> Section {
        guard let head = rest.first else { return .home }
        switch head {
        case "analytics": return .analytics
        case "deleted": return .deleted
        case "content":
            if rest.contains("deleted") { return .deleted }
            return rest.last == "analytics" ? .analytics : .content
        default: return .home
        }
    }
}
