import Foundation

/// The Admin app's own identity. It is one app for every brand (wiki AUN-TENANTS 3.5), so these are the platform's
/// (`sharedApps` in brands.json), not a brand's.
public enum AdminApp {
    public static let bundleID = "net.alummahnow.admin"
    public static let urlScheme = "alummahnow-admin"
    public static let userAgent = "AlUmmahNow-Admin-Apple"
}

/// A brand staff can open in the Admin app, with the app's sign-in clients for it.
public struct AdminBrand: Codable, Hashable, Sendable, Identifiable {
    public struct Clients: Codable, Hashable, Sendable {
        public var ios: String
        public var mac: String

        public init(ios: String, mac: String) {
            self.ios = ios
            self.mac = mac
        }
    }

    /// The ID the servers already store for Al Ummah Now. Work that names no tenant is its, and its data keeps the places
    /// it had before there were brands.
    public static let defaultID = "default"

    public var brand: AppBrand
    /// By environment: `production`, `qa`.
    public var clients: [String: Clients]
    public var id: String { brand.id }

    public init(brand: AppBrand, clients: [String: Clients] = [:]) {
        self.brand = brand
        self.clients = clients
    }

    /// The platform's brands, from the app's `AdminBrands.json`; only the app's own brand where there is no such file.
    public static func all(in bundle: Bundle = .main) -> [AdminBrand] {
        guard let url = bundle.url(forResource: "AdminBrands", withExtension: "json") else {
            return [AdminBrand(brand: .current)]
        }
        do {
            return try JSONDecoder().decode([AdminBrand].self, from: Data(contentsOf: url))
        } catch {
            AUNLog.admin.fault("AdminBrands.json can't be read: \(error)")
            return [AdminBrand(brand: .current)]
        }
    }

    /// The brand's sites in the build's environment. `build` is what Info.plist says, which is the default brand's.
    public func environment(build: AppEnvironment) -> AppEnvironment {
        if id == build.brand.id { return build }
        let client = clients[build.name == "prod" ? "production" : build.name]
        #if os(macOS)
            let clientID = client?.mac
        #else
            let clientID = client?.ios
        #endif
        return AppEnvironment(brand: brand, name: build.name, oauthClientID: clientID)
    }

    /// Where this brand's sign-in, settings and diagnostics live on the device. The default brand's places have no tenant
    /// in them, so an update keeps every sign-in and setting.
    public var storage: AdminBrandStorage { AdminBrandStorage(id: id) }
}

public struct AdminBrandStorage: Sendable {
    let id: String
    private var isDefault: Bool { id == AdminBrand.defaultID }

    public func keychainService(bundleID: String) -> String {
        isDefault ? "\(bundleID).accounts" : "\(bundleID).tenant.\(id).accounts"
    }

    public func defaults(bundleID: String, standard: UserDefaults = .standard) -> UserDefaults {
        if isDefault { return standard }
        guard let own = UserDefaults(suiteName: "\(bundleID).tenant.\(id)") else {
            // Only the app's own bundle ID and the global domain are refused, and this is neither.
            fatalError("No settings for tenant \(id)")
        }
        return own
    }

    public func filename(_ name: String) -> String { isDefault ? name : "tenant-\(id)-\(name)" }
}
