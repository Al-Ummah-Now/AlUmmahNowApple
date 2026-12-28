@_exported import AUNBrand
import Foundation
import os

public enum AUNLog {
    private static let subsystem = AppBrand.current.identifierPrefix
    public static let network = Logger(subsystem: subsystem, category: "network")
    public static let player = Logger(subsystem: subsystem, category: "player")
    public static let studio = Logger(subsystem: subsystem, category: "studio")
    public static let widgets = Logger(subsystem: subsystem, category: "widgets")
    /// The Admin app. Never log a URL, a token or a review's content here.
    public static let admin = Logger(subsystem: subsystem, category: "admin")
}

public struct AppEnvironment: Hashable, Sendable {
    public var name: String
    public var apiBaseURL: URL
    /// admin-api, which serves the public site settings such as the theme.
    public var adminAPIBaseURL: URL
    /// The OAuth issuer (auth worker).
    public var authIssuer: URL
    /// This app's public OAuth client on that issuer; nil for apps without sign-in.
    public var oauthClientID: String?
    /// The brand whose sites these are: the app's own, or the one open in the Admin app.
    public var brand: AppBrand

    public init(
        name: String, apiBaseURL: URL, adminAPIBaseURL: URL = AppEnvironment.qaAdminAPI,
        authIssuer: URL = AppEnvironment.qaAuthIssuer, oauthClientID: String? = nil,
        brand: AppBrand = .current
    ) {
        self.name = name
        self.apiBaseURL = apiBaseURL
        self.adminAPIBaseURL = adminAPIBaseURL
        self.authIssuer = authIssuer
        self.oauthClientID = oauthClientID
        self.brand = brand
    }

    /// The app's own QA sites: what a build without usable settings falls back to, never production.
    public static let qaAdminAPI = url(AppBrand.current.environments.qa.hosts.adminApi)
    public static let qaAuthIssuer = url(AppBrand.current.environments.qa.hosts.auth)
    public static let qa = AppEnvironment(name: "qa", apiBaseURL: url(AppBrand.current.environments.qa.hosts.api))

    /// A brand's environment, with the app's public OAuth client there.
    public init(brand: AppBrand, name: String, oauthClientID: String?) {
        let hosts = brand.site(named: name).hosts
        self.init(
            name: name, apiBaseURL: Self.url(hosts.api), adminAPIBaseURL: Self.url(hosts.adminApi),
            authIssuer: Self.url(hosts.auth), oauthClientID: oauthClientID, brand: brand)
    }

    private static func url(_ host: String) -> URL { URL(string: "https://\(host)")! }

    /// The brand's sites this API belongs to. Falls back to QA, never to production.
    public var site: AppBrand.Site {
        apiBaseURL.host().flatMap { brand.site(host: $0.lowercased()) } ?? brand.environments.qa
    }

    /// Public videos web origin of `apiBaseURL`'s environment. Falls back to QA, never to production.
    public var webBaseURL: URL {
        if let host = apiBaseURL.host()?.lowercased(), brand.site(host: host) == nil, host.contains(".api.") {
            let webHost = host.replacingOccurrences(of: ".api.", with: ".")
            if SafeInput.isSafeHostname(webHost), let url = URL(string: "https://\(webHost)") { return url }
        }
        return Self.url(site.hosts.web)
    }

    /// The site's live connection.
    public var realtimeURL: URL { URL(string: "wss://\(site.hosts.realtime)/ws")! }

    /// Reads the values the build configuration wrote to Info.plist. Falls back to QA, never to production.
    public static func fromInfoDictionary(_ info: [String: Any]?) -> AppEnvironment {
        guard let base = info?["AUNAPIBaseURL"] as? String, let url = URL(string: base), url.scheme == "https",
            let name = info?["AUNEnvironment"] as? String
        else { return .qa }
        func secure(_ key: String) -> URL? {
            (info?[key] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        }
        let client = (info?["AUNOAuthClientID"] as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 }
        return AppEnvironment(
            name: name, apiBaseURL: url, adminAPIBaseURL: secure("AUNAdminAPIBaseURL") ?? qaAdminAPI,
            authIssuer: secure("AUNAuthIssuer") ?? qaAuthIssuer, oauthClientID: client)
    }
}
