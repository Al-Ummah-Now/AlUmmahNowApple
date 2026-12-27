import Foundation

#if os(iOS) || os(macOS)
    import Network
    import Observation
    import Security
    @preconcurrency import UserNotifications
    #if os(iOS)
        import UIKit
    #endif

    /// Keychain-backed store (`AfterFirstUnlockThisDeviceOnly`) for pending offline APNs `DELETE` retries.
    public final class KeychainPendingPushUnregisterStore: PendingPushUnregisterStoring, @unchecked Sendable {
        private let service: String
        private let account: String
        private let lock = NSLock()

        public init(appRole: String, service: String = "\(AppBrand.current.identifierPrefix).push.pendingUnregister") {
            self.service = service
            self.account = appRole
        }

        public func load() -> [PendingPushUnregister] {
            lock.withLock { loadUnlocked() }
        }

        public func save(_ items: [PendingPushUnregister]) {
            lock.withLock { saveUnlocked(items) }
        }

        public func update(_ transform: ([PendingPushUnregister]) -> [PendingPushUnregister]) {
            lock.withLock { saveUnlocked(transform(loadUnlocked())) }
        }

        private func loadUnlocked() -> [PendingPushUnregister] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data else { return [] }
            return (try? JSONDecoder().decode([PendingPushUnregister].self, from: data)) ?? []
        }

        private func saveUnlocked(_ items: [PendingPushUnregister]) {
            let base: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            if items.isEmpty {
                SecItemDelete(base as CFDictionary)
                return
            }
            guard let data = try? JSONEncoder().encode(items) else { return }
            SecItemDelete(base as CFDictionary)
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    /// APNs registration for Viewer and Studio (`app: "viewer" | "studio"`), reusing the `AdminPush` pattern.
    @MainActor @Observable
    public final class AppPushController {
        public let appRole: String
        public private(set) var installID: String
        private let service: any AppPushRegistering
        private let center: UNUserNotificationCenter?
        private let pendingStore: any PendingPushUnregisterStoring
        private let defaults: UserDefaults
        private var hexToken: String?
        private var isFlushing = false
        @ObservationIgnored private var pathMonitor: NWPathMonitor?

        public init(
            appRole: String = "viewer",
            installID: String? = nil,
            service: any AppPushRegistering,
            center: UNUserNotificationCenter? = nil,
            pendingStore: any PendingPushUnregisterStoring = NoopPendingPushUnregisterStore(),
            monitorNetwork: Bool = false,
            defaults: UserDefaults = .standard
        ) {
            self.appRole = appRole
            self.defaults = defaults
            let key = "AUNPushInstallID.\(appRole)"
            if let installID {
                self.installID = installID
            } else if let saved = defaults.string(forKey: key) {
                self.installID = saved
            } else {
                let generated = "inst_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                defaults.set(generated, forKey: key)
                self.installID = generated
            }
            self.service = service
            self.center = center
            self.pendingStore = pendingStore
            if monitorNetwork {
                let monitor = NWPathMonitor()
                monitor.pathUpdateHandler = { [weak self] path in
                    guard path.status == .satisfied else { return }
                    Task { @MainActor [weak self] in
                        await self?.flushPendingUnregisters()
                    }
                }
                monitor.start(queue: DispatchQueue(label: "\(AppBrand.current.identifierPrefix).push.\(appRole).network"))
                self.pathMonitor = monitor
            }
        }

        deinit {
            pathMonitor?.cancel()
        }

        // swiftlint:disable display_format
        public static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
        // swiftlint:enable display_format

        #if os(macOS)
            /// Whether this build was signed with Push Notifications. Without it macOS gives no token.
            public static var isSignedForPush: Bool {
                guard let task = SecTaskCreateFromSelf(nil) else { return false }
                return SecTaskCopyValueForEntitlement(task, "com.apple.developer.aps-environment" as CFString, nil) != nil
            }
        #endif

        public func requestAuthorization() async -> Bool {
            guard let center else { return false }
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                AUNLog.network.error("Notification authorization failed: \(error)")
                return false
            }
        }

        public func didRegister(deviceToken: Data, language: AppLanguage) {
            hexToken = Self.hex(deviceToken)
            Task { await syncRegistration(language: language) }
        }

        public func syncRegistration(language: AppLanguage) async {
            await flushPendingUnregisters()
            guard let hexToken else { return }
            #if os(macOS)
                let platform = "macos"
            #else
                let platform =
                    ProcessInfo.processInfo.isiOSAppOnMac
                    ? "macos" : (UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios")
            #endif
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            do {
                try await service.register(
                    AppPushRegistration(
                        app: appRole, installID: installID, token: hexToken, platform: platform,
                        locale: language.rawValue, appVersion: version))
            } catch {
                AUNLog.network.error("Device push registration failed: \(error)")
            }
        }

        public func unregisterOnSignOut(bearerToken: String? = nil) async {
            let currentInstallID = installID
            do {
                try await service.unregister(installID: currentInstallID, bearerToken: bearerToken)
            } catch {
                AUNLog.network.error("Device push unregister failed: \(error)")
                if let bearerToken, !bearerToken.isEmpty, Self.shouldRetryUnregister(error) {
                    let item = PendingPushUnregister(installID: currentInstallID, bearerToken: bearerToken)
                    pendingStore.update { pending in
                        guard !pending.contains(where: { $0.installID == currentInstallID }) else { return pending }
                        return Array((pending + [item]).suffix(10))
                    }
                }
                // Rotate installID if server DELETE failed offline so a subsequent account never hits 409.
                let rotated = "inst_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                defaults.set(rotated, forKey: "AUNPushInstallID.\(appRole)")
                installID = rotated
            }
            center?.removeAllDeliveredNotifications()
        }

        public func flushPendingUnregisters() async {
            // One flush at a time (network monitor, foreground and registration can all ask at once).
            guard !isFlushing else { return }
            isFlushing = true
            defer { isFlushing = false }
            let pending = pendingStore.load()
            guard !pending.isEmpty else { return }
            var settled: [PendingPushUnregister] = []
            for item in pending {
                do {
                    try await service.unregister(installID: item.installID, bearerToken: item.bearerToken)
                    settled.append(item)
                } catch {
                    if !Self.shouldRetryUnregister(error) { settled.append(item) }
                }
            }
            guard !settled.isEmpty else { return }
            // Remove only what this flush settled from the latest queue: items appended meanwhile stay.
            pendingStore.update { latest in latest.filter { !settled.contains($0) } }
        }

        private static func shouldRetryUnregister(_ error: any Error) -> Bool {
            if let core = error as? CoreError {
                switch core {
                case .signInRequired, .forbidden, .notFound: return false
                default: return true
                }
            }
            return true
        }
    }
#endif
