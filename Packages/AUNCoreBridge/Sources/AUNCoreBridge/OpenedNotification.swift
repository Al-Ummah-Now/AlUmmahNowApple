import Foundation
import Observation

/// Where a notification points. The server sends a path on the site without a language (`/video/<id>`,
/// `/studio/<channel>/content/live/<id>`, `/upgrade`).
public struct NotificationAddress: Equatable, Sendable {
    /// The path's parts, without a language.
    public let segments: [String]
    private let query: String?

    /// Nil for anything but a path on the site.
    public init?(_ action: String) {
        guard action.hasPrefix("/"), !action.hasPrefix("//"), !action.contains("\\"),
            action.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
            let path = URLComponents(string: action), path.host == nil
        else { return nil }
        var segments = path.percentEncodedPath.split(separator: "/").compactMap { String($0).removingPercentEncoding }
        guard segments.allSatisfy(SafeInput.isSafePathSegment) else { return nil }
        if let first = segments.first, AppLanguage(rawValue: first) != nil { segments.removeFirst() }
        self.segments = segments
        query = path.percentEncodedQuery
    }

    public func queryValue(_ name: String) -> String? {
        var parts = URLComponents()
        parts.percentEncodedQuery = query
        return parts.queryItems?.first { $0.name == name }?.value
    }

    /// Its page on the site, in the app's language.
    public func page(on site: URL, language: AppLanguage) -> URL? {
        guard var page = URLComponents(url: site, resolvingAgainstBaseURL: true) else { return nil }
        page.path = "/" + ([language.rawValue] + segments).joined(separator: "/")
        page.percentEncodedQuery = query
        page.fragment = nil
        guard let url = page.url, SafeInput.isSafeExternalURL(url) else { return nil }
        return url
    }
}

/// The system notification the person opened, kept until the app's window is there to show where it leads.
@MainActor @Observable
public final class OpenedNotification {
    public struct Item: Equatable, Sendable {
        public var action: String
        /// Its row in the notification list, which opening it reads.
        public var id: String?
        /// What kind it is (`uploadReady`), as in `NotificationEntry.notificationKey`.
        public var key: String?

        public init(action: String, id: String? = nil, key: String? = nil) {
            self.action = action
            self.id = id
            self.key = key
        }

        /// The push as the server sends it: the path in `url`, beside `notificationId`, `key` and `params`.
        public init?(userInfo: [AnyHashable: Any]) {
            guard let action = userInfo["url"] as? String else { return nil }
            self.init(action: action, id: userInfo["notificationId"] as? String, key: userInfo["key"] as? String)
        }
    }

    public static let shared = OpenedNotification()

    public private(set) var item: Item?

    public init() {}

    public func open(_ item: Item) { self.item = item }

    /// The notification, once.
    public func take() -> Item? {
        defer { item = nil }
        return item
    }

    /// `-AUNOpenNotification <path>` stands in for a tap on a system notification, for UI automation.
    public func openForAutomation(_ defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "AUNUseFixtures"), let action = defaults.string(forKey: "AUNOpenNotification") else {
            return
        }
        open(Item(action: action))
    }
}

#if os(iOS) || os(macOS)
    @preconcurrency import UserNotifications

    extension OpenedNotification {
        /// A tap on a notification, from the app's `UNUserNotificationCenterDelegate`.
        public nonisolated static func tapped(_ response: UNNotificationResponse) async {
            guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
                let item = Item(userInfo: response.notification.request.content.userInfo)
            else { return }
            await MainActor.run {
                shared.open(item)
                #if os(macOS)
                    MacWindow.bringBack()
                #endif
            }
        }
    }
#endif

#if os(macOS)
    import AppKit

    /// The window of a Mac app that runs on with its windows closed.
    @MainActor
    public enum MacWindow {
        /// Opening the app again, as a click on its Dock icon does, brings the main window back when none is open. What
        /// was tapped waits for that.
        public static func bringBack() {
            guard !NSApp.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) else { return }
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init()) { _, error in
                if let error { AUNLog.network.error("The app's window did not open: \(error)") }
            }
        }

        /// `-AUNOpenNotificationOnceClosed <path>` stands in for a tap while no window is open, for UI automation.
        public static func onceClosedForAutomation(_ tap: @escaping @MainActor (String) -> Void) {
            guard let action = UserDefaults.standard.string(forKey: "AUNOpenNotificationOnceClosed") else { return }
            Task { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification).map({ _ in () }) {
                    try? await Task.sleep(for: .seconds(1))
                    tap(action)
                    bringBack()
                    return
                }
            }
        }
    }
#endif
