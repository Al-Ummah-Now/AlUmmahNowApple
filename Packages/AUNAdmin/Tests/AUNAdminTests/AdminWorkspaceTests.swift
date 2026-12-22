import AUNCoreBridge
import AUNDesign
import AUNStudio
import Foundation
import Testing

@testable import AUNAdmin

@MainActor
struct AdminWorkspaceTests {
    private let defaults = UserDefaults(suiteName: "admin-workspace-\(UUID().uuidString)")!
    private let push = AdminPush(center: nil)

    private var brands: [AdminBrand] {
        var other = AppBrand.current
        other.id = "other"
        return [AdminBrand(brand: .current), AdminBrand(brand: other)]
    }

    private func workspace(_ brands: [AdminBrand]) -> AdminWorkspace {
        AdminWorkspace(brands: brands, push: push, defaults: defaults) { brand in
            let review = FixtureReviewService()
            let settings = UserDefaults(suiteName: "admin-desk-\(brand.id)-\(UUID().uuidString)")!
            let services = AdminServices(
                accounts: FixtureAccountService(signedIn: [StudioAccount(id: "staff-\(brand.id)")]), review: review, push: review)
            return AdminWorkspace.Desk(
                brand: brand,
                session: AdminSession(
                    services: services, authenticator: FixtureWebAuthenticator(), lock: FixtureDeviceUnlock(),
                    installID: "install-\(brand.id)", network: NetworkMonitor(forcedOffline: false)),
                settings: AppSettings(defaults: settings), siteTheme: SiteThemeStore(service: nil, defaults: settings))
        }
    }

    @Test func oneBrandHasNothingToChoose() {
        let workspace = workspace([AdminBrand(brand: .current)])
        #expect(!workspace.hasSeveralBrands)
        #expect(workspace.desk.brand.id == "default")
        #expect(!workspace.open("other"))
        #expect(defaults.string(forKey: AdminWorkspace.rememberedKey) == nil)
    }

    @Test func eachBrandHasItsOwnSignInAndTheLastOneIsRemembered() async {
        let workspace = workspace(brands)
        let first = workspace.desk
        await first.session.start()
        first.settings.languageChoice = .ar
        #expect(workspace.open("other"))
        #expect(workspace.desk.session !== first.session)
        #expect(workspace.desk.session.phase == .loading)
        await workspace.desk.session.start()
        #expect(workspace.desk.session.account?.id == "staff-other")
        #expect(workspace.desk.settings !== first.settings)
        #expect(self.workspace(brands).desk.brand.id == "other")
        // Back to the same session, so there is never a second one refreshing the same token.
        #expect(workspace.open("default"))
        #expect(workspace.desk.session === first.session)
    }

    @Test func aBrandThatLeftTheListIsNotOpened() {
        defaults.set("gone", forKey: AdminWorkspace.rememberedKey)
        #expect(workspace(brands).desk.brand.id == "default")
    }

    @Test func anAlertOpensItsOwnBrand() async {
        let workspace = workspace(brands)
        await push.handle(actionIdentifier: AdminPush.openAction, userInfo: ["reviewId": "r1", "tenant": "other"])
        #expect(workspace.desk.brand.id == "other")
        #expect(push.pendingReviewID == "r1")
        // Without the field it is the default brand's.
        await push.handle(actionIdentifier: AdminPush.openAction, userInfo: ["reviewId": "r2"])
        #expect(workspace.desk.brand.id == "default")
        #expect(push.pendingReviewID == "r2")
    }

    @Test func anAlertOfAnUnknownBrandOpensNothing() async {
        let workspace = workspace(brands)
        await push.handle(actionIdentifier: AdminPush.openAction, userInfo: ["reviewId": "r1", "tenant": "gone"])
        #expect(workspace.desk.brand.id == "default")
        #expect(push.pendingReviewID == nil)
    }
}
