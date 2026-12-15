import Foundation

/// The links Studio's Share buttons give: the same links the web's Share buttons copy (shared-types `shortLinkUrl` via
/// `ShortLinks`). A channel by `/@handle`, else `/c/<id>`; a playlist by `/l/<id>` while it is public or unlisted (the
/// web shows no Share on a private list). Arabic adds `?lang=ar`; English adds nothing. Where the environment has no
/// short-link host, or the Worker would refuse the handle, the page's own URL is shared, as on the web
/// (`channelPath`, `/{locale}/playlist/<id>`). Nil: nothing to share.
public enum StudioShareLinks {
    public static func channel(_ channel: StudioChannel, environment: AppEnvironment, language: AppLanguage) -> URL? {
        let handle = channel.handle.map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }.flatMap { $0.isEmpty ? nil : $0 }
        let page = environment.webBaseURL.appending(path: language.rawValue)
        let fallback =
            handle.map { page.appending(component: "@\($0)") }
            ?? page.appending(path: "channels").appending(component: channel.id)
        return ShortLinks.shareURL(
            for: .channel(id: channel.id, handle: handle), siteOrigin: environment.apiBaseURL, fallback: fallback,
            language: language, isPrivate: false)
    }

    public static func playlist(_ playlist: StudioPlaylist, environment: AppEnvironment, language: AppLanguage) -> URL? {
        let fallback = environment.webBaseURL.appending(path: "\(language.rawValue)/playlist").appending(component: playlist.id)
        return ShortLinks.shareURL(
            for: .playlist(playlist.id), siteOrigin: environment.apiBaseURL, fallback: fallback, language: language,
            isPrivate: !playlist.isPublic && !playlist.isUnlisted)
    }
}
