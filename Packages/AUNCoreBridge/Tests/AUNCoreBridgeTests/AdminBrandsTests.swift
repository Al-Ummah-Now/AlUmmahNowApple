import Foundation
import Testing

@testable import AUNCoreBridge

@Suite struct AdminBrandsTests {
    static let other: AdminBrand = {
        var brand = AppBrand.current
        brand.id = "other"
        brand.zones = ["nimbus-video.example", "nimbus-link.example"]
        brand.environments.production.hosts.adminApi = "admin.api.nimbus-video.example"
        brand.environments.production.hosts.shortLinks = "nimbus-link.example"
        brand.environments.qa.hosts.adminApi = "admin.api.qa.nimbus-video.example"
        brand.environments.qa.hosts.auth = "auth.qa.nimbus-video.example"
        return AdminBrand(brand: brand, clients: ["qa": .init(ios: "ios-qa", mac: "mac-qa")])
    }()

    @Test func theDefaultBrandKeepsItsPlacesAndItsBuildSettings() {
        let brand = AdminBrand(brand: .current)
        #expect(brand.storage.keychainService(bundleID: "net.alummahnow.admin") == "net.alummahnow.admin.accounts")
        #expect(brand.storage.defaults(bundleID: "net.alummahnow.admin") === UserDefaults.standard)
        #expect(brand.storage.filename("admin-telemetry-buffer.json") == "admin-telemetry-buffer.json")
        let build = AppEnvironment(
            name: "qa", apiBaseURL: URL(string: "https://videos.api.qa.alummahnow.net")!, oauthClientID: "c")
        #expect(brand.environment(build: build) == build)
    }

    @Test func anotherBrandHasItsOwnHostsClientAndPlaces() {
        let environment = Self.other.environment(build: AppEnvironment.qa)
        #expect(environment.adminAPIBaseURL.absoluteString == "https://admin.api.qa.nimbus-video.example")
        #expect(environment.authIssuer.absoluteString == "https://auth.qa.nimbus-video.example")
        #if os(macOS)
            #expect(environment.oauthClientID == "mac-qa")
        #else
            #expect(environment.oauthClientID == "ios-qa")
        #endif
        let storage = Self.other.storage
        #expect(storage.keychainService(bundleID: "a.b") == "a.b.tenant.other.accounts")
        #expect(storage.defaults(bundleID: "a.b") !== UserDefaults.standard)
        #expect(storage.filename("x.json") == "tenant-other-x.json")
    }

    /// No client on the list: sign-in can't start, rather than using another brand's.
    @Test func aBrandWithoutAClientHasNone() {
        var prod = AppEnvironment.qa
        prod.name = "prod"
        prod.oauthClientID = "default-client"
        #expect(Self.other.environment(build: prod).oauthClientID == nil)
    }

    @Test func aBrandMakesShortLinksForItsOwnSitesOnly() {
        let brand = Self.other.brand
        #expect(ShortLinks.shortLinkOriginFor("videos.nimbus-video.example", brand: brand)?.host() == "nimbus-link.example")
        #expect(ShortLinks.shortLinkOriginFor("videos.alummahnow.net", brand: brand) == nil)
        #expect(ShortLinks.shortLinkOriginFor("videos.nimbus-video.example") == nil)
    }
}
