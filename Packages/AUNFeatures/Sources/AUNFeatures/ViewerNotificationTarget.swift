import AUNCoreBridge
import Foundation
import Observation

#if os(macOS)
    import AUNDesign
    import SwiftUI
#endif

/// Where a notification leads. The server sends a path without a language (`/video/<id>`, `/live/<id>`, `/post/<id>`,
/// `/channels/<id>?tab=community`, `/settings/channel-invites`, `/studio/…`, `/upgrade`): what the app has a screen for
/// opens there, and the rest opens its page on the site.
public enum ViewerNotificationTarget: Equatable, Sendable {
    case screen(ViewerDestination)
    case page(URL)

    /// Nil for anything but a path on the site.
    public init?(action: String, site: URL, language: AppLanguage) {
        guard action.hasPrefix("/"), !action.hasPrefix("//"), !action.contains("\\"),
            action.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
            let path = URLComponents(string: action), path.host == nil
        else { return nil }
        var segments = path.percentEncodedPath.split(separator: "/").compactMap { String($0).removingPercentEncoding }
        guard segments.allSatisfy(SafeInput.isSafePathSegment) else { return nil }
        if let first = segments.first, AppLanguage(rawValue: first) != nil { segments.removeFirst() }
        if let screen = Self.screen(segments, tab: path.queryItems?.first { $0.name == "tab" }?.value) {
            self = .screen(screen)
            return
        }
        guard var page = URLComponents(url: site, resolvingAgainstBaseURL: true) else { return nil }
        page.path = "/" + ([language.rawValue] + segments).joined(separator: "/")
        page.percentEncodedQuery = path.percentEncodedQuery
        page.fragment = nil
        guard let url = page.url, SafeInput.isSafeExternalURL(url) else { return nil }
        self = .page(url)
    }

    private static func screen(_ segments: [String], tab: String?) -> ViewerDestination? {
        guard segments.count >= 2 else { return nil }
        let id = segments[1]
        switch (segments[0], segments.dropFirst(2).first) {
        case ("video", nil), ("shorts", nil): return .video(id)
        case ("live", nil): return .live(id)
        case ("post", nil): return .post(id)
        // `/channel/<id>` and `/channel/<id>/community`: what notifications stored before December 2026 carry.
        case ("channels", nil), ("channel", nil): return tab == "community" ? .channelPosts(id) : .channel(id)
        case ("channel", "community"): return .channelPosts(id)
        default: return nil
        }
    }
}

/// The system notification the viewer opened, kept until the app's window is there to show where it leads.
@MainActor @Observable
public final class ViewerOpenedNotification {
    public struct Item: Equatable, Sendable {
        public var action: String
        /// Its row in the notification list, which opening it reads.
        public var id: String?

        public init(action: String, id: String? = nil) {
            self.action = action
            self.id = id
        }

        /// The push as the server sends it: the path in `url`, beside `notificationId`, `key` and `params`.
        public init?(userInfo: [AnyHashable: Any]) {
            guard let action = userInfo["url"] as? String else { return nil }
            self.init(action: action, id: userInfo["notificationId"] as? String)
        }
    }

    public static let shared = ViewerOpenedNotification()

    public private(set) var item: Item?

    public init() {}

    public func open(_ item: Item) { self.item = item }

    /// The notification, once.
    func take() -> Item? {
        defer { item = nil }
        return item
    }

    /// `-AUNOpenNotification <path>` stands in for a tap on a system notification, for UI automation.
    func openForAutomation(_ defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "AUNUseFixtures"), let action = defaults.string(forKey: "AUNOpenNotification") else {
            return
        }
        open(Item(action: action))
    }
}

extension ViewerNotificationTarget {
    /// Shows where a notification leads: a screen of the app, or its page on the site in the browser.
    @MainActor
    static func open(
        _ action: String, site: URL, language: AppLanguage, screen: (ViewerDestination) -> Void, page: (URL) -> Void
    ) {
        switch Self(action: action, site: site, language: language) {
        case .screen(let destination): screen(destination)
        case .page(let url): page(url)
        case nil: AUNLog.network.error("A notification without a page")
        }
    }
}

#if os(macOS)
    extension View {
        /// A tap on a system notification, also the one that started the app, opens here and is read. Every window has
        /// this, as any of them can be the only one: the first to see the notification takes it.
        func opensSystemNotifications(
            core: CoreBridge, open: @escaping (ViewerDestination) -> Void,
            counted: @escaping (NotificationBadge) -> Void = { _ in }
        ) -> some View {
            modifier(OpensSystemNotifications(core: core, open: open, counted: counted))
        }
    }

    private struct OpensSystemNotifications: ViewModifier {
        @Environment(\.l10n) private var l10n
        @Environment(\.openURL) private var openURL
        let core: CoreBridge
        let open: (ViewerDestination) -> Void
        let counted: (NotificationBadge) -> Void

        func body(content: Content) -> some View {
            content.onChange(of: ViewerOpenedNotification.shared.item, initial: true) {
                guard let item = ViewerOpenedNotification.shared.take() else { return }
                ViewerNotificationTarget.open(
                    item.action, site: core.environment.webBaseURL, language: l10n.language, screen: open,
                    page: { openURL($0) })
                guard let id = item.id else { return }
                Task { if let badge = try? await core.notifications.setRead(true, ids: [id]) { counted(badge) } }
            }
        }
    }
#endif
