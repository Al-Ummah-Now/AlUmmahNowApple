import Foundation

/// One brand of the platform (a tenant, wiki AUN-TENANTS): its names, hosts, app IDs and links. A Viewer or Studio app
/// carries only its own, in `Brand.json`; the Admin app also carries the list it can open. `scripts/brands.py` writes
/// the files from the platform's `brands.json`.
public struct AppBrand: Codable, Hashable, Sendable, Identifiable {
    public struct Name: Codable, Hashable, Sendable {
        public var en: String
        public var ar: String

        public init(en: String, ar: String) {
            self.en = en
            self.ar = ar
        }
    }

    /// How Arabic verbs and adjectives agree with the name.
    public enum Gender: String, Codable, Hashable, Sendable { case feminine, masculine }

    /// Host names, without a scheme.
    public struct Hosts: Codable, Hashable, Sendable {
        public var web: String
        public var api: String
        public var adminApi: String
        public var auth: String
        public var shortLinks: String
        /// The live connection (`wss://<host>/ws`).
        public var realtime: String

        /// The WebAuthn relying party: the sign-in host without `auth.`.
        public var passkeyDomain: String { auth.hasPrefix("auth.") ? String(auth.dropFirst(5)) : auth }
    }

    /// Support and legal pages, with `{lang}` where the language goes.
    public struct Links: Codable, Hashable, Sendable {
        public var help: String
        public var contact: String
        public var guidelines: String
        public var privacy: String
        public var terms: String
    }

    public struct Site: Codable, Hashable, Sendable {
        public var hosts: Hosts
        public var linkDomains: [String]
        public var links: Links
    }

    public struct Sites: Codable, Hashable, Sendable {
        public var production: Site
        public var stage: Site
        public var qa: Site

        public var all: [Site] { [production, stage, qa] }
    }

    public struct Apps: Codable, Hashable, Sendable {
        public var viewer: String
        public var viewerClip: String
        public var viewerTv: String
        public var viewerMac: String
        public var studio: String
        public var studioMac: String
    }

    public struct Schemes: Codable, Hashable, Sendable {
        public var viewer: String
        public var studio: String

        public init(viewer: String, studio: String) {
            self.viewer = viewer
            self.studio = studio
        }
    }

    /// The tenant ID.
    public var id: String
    public var name: Name
    public var arabicGender: Gender
    /// The name in one word, for user agents.
    public var token: String
    /// What Keychain services, background sessions and logs start with. It never changes once a brand's apps are out.
    public var identifierPrefix: String
    public var supportEmail: String
    /// The Fanous theme before the site's own has been read.
    public var theme: String
    /// `#RRGGBB`, the App Clip's button. The Clip has no Fanous themes.
    public var clipAccent: String
    /// Where Studio for Mac is downloaded from, for a brand that offers it outside the App Store.
    public var downloadPage: URL?
    public var apps: Apps
    public var urlSchemes: Schemes
    /// The domains that are this brand's alone.
    public var zones: [String]
    public var environments: Sites

    public func name(arabic: Bool) -> String { arabic ? name.ar : name.en }

    /// The environment an app name such as `prod` or `qa` (`AUNEnvironment`) points at. Anything else is QA, never
    /// production.
    public func site(named environment: String) -> Site {
        switch environment {
        case "prod", "production": environments.production
        case "stage": environments.stage
        default: environments.qa
        }
    }

    /// The environment an API or site host belongs to.
    public func site(host: String) -> Site? {
        environments.all.first { $0.hosts.api == host || $0.hosts.web == host }
    }

    /// Hosts whose links open the apps, in every environment.
    public var webHosts: Set<String> { Set(environments.all.map(\.hosts.web)) }
    public var shortLinkHosts: Set<String> { Set(environments.all.map(\.hosts.shortLinks)) }

    /// Whether a host is under one of the brand's own domains.
    public func owns(host: String) -> Bool { zones.contains { host == $0 || host.hasSuffix(".\($0)") } }

    /// `{brand}` in a string becomes the brand's name.
    public func filled(_ text: String, arabic: Bool) -> String {
        text.replacingOccurrences(of: "{brand}", with: name(arabic: arabic))
    }
}

extension AppBrand {
    /// The brand this app was built for.
    public static let current = load(from: .main)

    static func load(from bundle: Bundle) -> AppBrand {
        if let url = bundle.url(forResource: "Brand", withExtension: "json") {
            do {
                return try decode(Data(contentsOf: url))
            } catch {
                fatalError("Brand.json can't be read: \(error)")
            }
        }
        #if DEBUG
            // Package tests and previews run without an app bundle.
            return debug
        #else
            // Never another brand's values instead: CI checks that every built app has the file (brands.py check-app).
            fatalError("This app has no Brand.json")
        #endif
    }

    static func decode(_ data: Data) throws -> AppBrand { try JSONDecoder().decode(AppBrand.self, from: data) }

    #if DEBUG
        static let debug: AppBrand = {
            do {
                return try decode(Data(debugBrandJSON.utf8))
            } catch {
                fatalError("The generated debug brand can't be read: \(error)")
            }
        }()
    #endif
}
