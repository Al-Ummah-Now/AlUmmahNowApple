import AUNCoreBridge
import Foundation
import Observation
@preconcurrency import UserNotifications

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// Review alerts (wiki AUN-ADMIN-NATIVE, Alerts): APNs straight to this app's bundle id, Time Sensitive, actions Open
/// and Claim only (never approve or reject from a notification), no attachments, and nothing sensitive in the text
/// ("Video held for review · NSFW · 4 min left"). A silent push with `type: review_clear` removes delivered alerts
/// when someone claims the item.
///
/// The other alerts (`type: staff_alert`: reports, the site, costs, approvals, a followed review) say one fixed sentence,
/// and a tap opens the page they are about.
@MainActor @Observable
public final class AdminPush: NSObject {
    public static let category = "REVIEW_HELD"
    public static let openAction = "OPEN"
    public static let claimAction = "CLAIM"

    /// The review a notification asked to open; the shell selects it.
    public var pendingReviewID: String?
    /// The page a widget or a tile asked for, until the shell is there to open it.
    var pendingPage: AdminPage?
    /// The brand open in the app (``AdminWorkspace``), and how to open another one.
    @ObservationIgnored var brandID = AdminBrand.defaultID
    @ObservationIgnored var hasSeveralBrands = false
    @ObservationIgnored var openBrand: ((String) -> Bool)?
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var session: AdminSession?
    /// The app's language, which the alerts come in.
    @ObservationIgnored private var language = AppLanguage.en
    @ObservationIgnored private let center: UNUserNotificationCenter?
    @ObservationIgnored private let defaults: UserDefaults
    /// The system lets no alerts of this app through; only its own settings change that.
    private(set) var isBlocked = false
    /// Whether the open brand's alerts come to this device.
    private(set) var isOn = true

    /// `center` is nil in UI tests and previews: nothing is asked or registered there.
    public init(center: UNUserNotificationCenter?, defaults: UserDefaults = .standard) {
        self.center = center
        self.defaults = defaults
        super.init()
        isOn = !isOff
    }

    /// Turned off here, for the open brand.
    private var isOff: Bool {
        get { defaults.bool(forKey: "AUNAdminAlertsOff.\(brandID)") }
        set { defaults.set(newValue, forKey: "AUNAdminAlertsOff.\(brandID)") }
    }

    /// The system's settings of this app's alerts.
    static let systemSettings: URL? = {
        #if os(iOS)
            URL(string: UIApplication.openNotificationSettingsURLString)
        #else
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #endif
    }()

    /// Reads again what the system allows: it may have been changed there.
    func look() async {
        isOn = !isOff
        guard let center else { return }
        isBlocked = await center.notificationSettings().authorizationStatus == .denied
    }

    /// Turns the open brand's alerts on this device on or off; what was chosen counts once the server has it.
    func turn(_ isOn: Bool) async throws {
        guard let session else { throw CoreError.signInRequired }
        if isOn {
            if let token { try await register(token, session) }
            isOff = false
            // Without a token the system is asked for one, which registers this device.
            if token == nil, center != nil { Self.askSystem() }
        } else {
            // A device the server does not know gets no alerts, which is what was asked for.
            do { try await session.services.push.unregister(installID: session.installID) } catch CoreError.notFound {}
            isOff = true
        }
        self.isOn = isOn
    }

    private static func askSystem() {
        #if os(iOS)
            UIApplication.shared.registerForRemoteNotifications()
        #else
            NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    /// Asks for alerts once the reviewer is signed in, and registers the action buttons.
    public func requestAuthorization(l10n: (String) -> String) async -> Bool {
        guard let center else { return false }
        let open = UNNotificationAction(identifier: Self.openAction, title: l10n("admin.push.open"), options: [.foreground])
        let claim = UNNotificationAction(
            identifier: Self.claimAction, title: l10n("admin.push.claim"), options: [.foreground, .authenticationRequired])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [open, claim], intentIdentifiers: [], options: [])
        ])
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            AUNLog.admin.error("Notification permission failed: \(error)")
            return false
        }
    }

    // swiftlint:disable display_format
    /// The APNs device token, as the registry wants it (hex). Never logged.
    public static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }
    // swiftlint:enable display_format

    public func didRegister(deviceToken: Data) {
        token = Self.hex(deviceToken)
        Task { await registerIfReady() }
    }

    /// Called when the session reaches `ready`, and again when the app's language changes.
    public func attach(_ session: AdminSession, language: AppLanguage) {
        self.session = session
        self.language = language
        Task { await registerIfReady() }
    }

    /// Another brand was opened: its session registers this device with its own API once it is ready.
    func moved(to id: String) {
        brandID = id
        session = nil
        pendingReviewID = nil
        pendingPage = nil
        isOn = !isOff
    }

    /// The tenant an alert belongs to. One without the field is the default brand's.
    private static func tenant(_ userInfo: [AnyHashable: Any]) -> String {
        userInfo["tenant"] as? String ?? AdminBrand.defaultID
    }

    /// Opens an item, in its own brand. False when this app does not know the brand.
    @discardableResult
    func open(reviewID: String, tenant: String) -> Bool {
        if tenant != brandID, openBrand?(tenant) != true { return false }
        pendingReviewID = reviewID
        return true
    }

    /// `<scheme>://page/<name>` opens a page (`AdminPage`), from a widget or a tile; `<scheme>://review/<id>` one item, in
    /// the brand `?tenant=<id>` names.
    func open(_ url: URL) {
        guard url.scheme == AdminApp.urlScheme else { return }
        let path = url.pathComponents.filter { $0 != "/" }.joined(separator: "/")
        if url.host == "page" {
            pendingPage = AdminPage(path: path)
        } else if url.host == "review", ReviewID.isValid(path) {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            open(reviewID: path, tenant: items.first { $0.name == "tenant" }?.value ?? brandID)
        }
    }

    private func registerIfReady() async {
        guard !isOff, let token, let session, session.phase == .ready else { return }
        do { try await register(token, session) } catch { AUNLog.admin.error("Push registration failed: \(error)") }
    }

    private func register(_ token: String, _ session: AdminSession) async throws {
        #if os(macOS)
            let platform = "macos"
        #else
            let platform = ProcessInfo.processInfo.isiOSAppOnMac ? "macos" : (Self.isPad ? "ipados" : "ios")
        #endif
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        try await session.services.push.register(
            installID: session.installID, token: token, platform: platform, locale: language.rawValue, appVersion: version)
    }

    #if os(iOS)
        private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    #endif

    /// A tap on an alert or one of its buttons.
    public func handle(actionIdentifier: String, userInfo: [AnyHashable: Any]) async {
        if userInfo["type"] as? String == "staff_alert" { return openStaffAlert(userInfo) }
        guard let reviewID = userInfo["reviewId"] as? String, ReviewID.isValid(reviewID) else { return }
        let tenant = Self.tenant(userInfo)
        if actionIdentifier == Self.claimAction, tenant == brandID, let session, session.phase == .ready {
            try? await session.services.review.claim(reviewID)
        }
        open(reviewID: reviewID, tenant: tenant)
    }

    private func openStaffAlert(_ userInfo: [AnyHashable: Any]) {
        let tenant = Self.tenant(userInfo)
        let page: AdminPage
        switch (userInfo["alert"] as? String).flatMap(AdminPushAlert.init(rawValue:)) {
        case .overdueReports: page = .decisions(.reports)
        case .approvals: page = .decisions(.approvals)
        case .siteDown: page = .site
        case .costs: page = .figure(.costs)
        case .reviewDecided:
            // Its address ends in the review.
            guard let id = (userInfo["url"] as? String)?.split(separator: "/").last.map(String.init), ReviewID.isValid(id)
            else { return }
            open(reviewID: id, tenant: tenant)
            return
        case .reviewWaiting, nil: return
        }
        if tenant != brandID, openBrand?(tenant) != true { return }
        pendingPage = page
    }

    /// A silent push (`content-available`) that removes alerts for items someone else claimed or decided.
    public func handleSilent(userInfo: [AnyHashable: Any]) async {
        guard let center, userInfo["type"] as? String == "review_clear" else { return }
        let ids = Set(userInfo["reviewIds"] as? [String] ?? [userInfo["reviewId"] as? String].compactMap { $0 })
        guard !ids.isEmpty else { return }
        let tenant = Self.tenant(userInfo)
        let delivered = await center.deliveredNotifications()
        let remove = delivered.map { ($0.request.identifier, $0.request.content.userInfo) }
            .filter { ids.contains($0.1["reviewId"] as? String ?? "") && Self.tenant($0.1) == tenant }
            .map(\.0)
        center.removeDeliveredNotifications(withIdentifiers: remove)
    }

    /// Sign-out: nothing left on screen for a signed-out reviewer. Another brand's alerts stay: its sign-in does too.
    public func clearAll() {
        guard let center else { return }
        guard hasSeveralBrands else { return center.removeAllDeliveredNotifications() }
        let tenant = brandID
        Task {
            let delivered = await center.deliveredNotifications()
            center.removeDeliveredNotifications(
                withIdentifiers: delivered.filter { Self.tenant($0.request.content.userInfo) == tenant }
                    .map(\.request.identifier))
        }
    }
}
