import AUNCoreBridge
import Foundation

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
        guard let address = NotificationAddress(action) else { return nil }
        if let screen = Self.screen(address.segments, tab: address.queryValue("tab")) {
            self = .screen(screen)
        } else if let url = address.page(on: site, language: language) {
            self = .page(url)
        } else {
            return nil
        }
    }

    private static func screen(_ segments: [String], tab: String?) -> ViewerDestination? {
        guard segments.count >= 2 else { return nil }
        let id = segments[1]
        switch (segments[0], segments.dropFirst(2).first) {
        case ("video", nil): return .video(id)
        case ("shorts", nil): return .short(ShortsQueue(id: id))
        case ("live", nil): return .live(id)
        case ("post", nil): return .post(id)
        // `/channel/<id>` and `/channel/<id>/community`: what notifications stored before December 2026 carry.
        case ("channels", nil), ("channel", nil): return tab == "community" ? .channelPosts(id) : .channel(id)
        case ("channel", "community"): return .channelPosts(id)
        default: return nil
        }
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
            content.onChange(of: OpenedNotification.shared.item, initial: true) {
                guard let item = OpenedNotification.shared.take() else { return }
                ViewerNotificationTarget.open(
                    item.action, site: core.environment.webBaseURL, language: l10n.language, screen: open,
                    page: { openURL($0) })
                guard let id = item.id else { return }
                Task { if let badge = try? await core.notifications.setRead(true, ids: [id]) { counted(badge) } }
            }
        }
    }
#endif
