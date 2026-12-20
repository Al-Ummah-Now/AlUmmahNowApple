import Foundation
import Testing

@testable import AUNBrand

@Suite struct AppBrandTests {
    private let brand = AppBrand.current

    /// Tests have no app bundle, so this is Al Ummah Now. Keychain items, background sessions and downloads already on
    /// people's devices are found by these values: changing one signs people out or loses their uploads.
    @Test func alUmmahNowKeepsItsIdentifiers() {
        #expect(brand.id == "default")
        #expect(brand.name == AppBrand.Name(en: "Al Ummah Now", ar: "الأمة الآن"))
        #expect(brand.identifierPrefix == "net.alummahnow")
        #expect(brand.token == "AlUmmahNow")
        #expect(brand.urlSchemes == AppBrand.Schemes(viewer: "alummahnow", studio: "alummahnow-studio"))
        #expect(brand.apps.viewer == "net.alummahnow.viewer")
        #expect(brand.apps.studioMac == "net.alummahnow.studio.mac")
    }

    @Test func linksOpenFromEveryEnvironmentOfTheBrand() {
        #expect(brand.webHosts == ["videos.alummahnow.net", "videos.qa.alummahnow.net", "videos.stage.alummahnow.net"])
        #expect(brand.shortLinkHosts == ["alummahnow.link", "qa.alummahnow.link", "stage.alummahnow.link"])
        #expect(brand.environments.qa.hosts.passkeyDomain == "qa.alummahnow.net")
    }

    @Test func anUnknownEnvironmentIsQANeverProduction() {
        #expect(brand.site(named: "prod") == brand.environments.production)
        #expect(brand.site(named: "dev") == brand.environments.qa)
        #expect(brand.site(host: "videos.api.other.example") == nil)
    }

    @Test func ownsItsOwnDomainsOnly() {
        #expect(brand.owns(host: "alummahnow.net"))
        #expect(brand.owns(host: "images.alummahnow.net"))
        #expect(!brand.owns(host: "notalummahnow.net"))
        #expect(!brand.owns(host: "alummahnow.net.example.com"))
    }

    @Test func aFileWithoutAValueIsRefused() {
        #expect(throws: (any Error).self) { try AppBrand.decode(Data(#"{"id":"other"}"#.utf8)) }
    }
}
