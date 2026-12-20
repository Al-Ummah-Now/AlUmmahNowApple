import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// The brand open in the Admin app. Each brand has its own sign-in, queue, cache and settings (``Desk``); the app
/// remembers the last one opened. The brand chooser's screens wait for the approved design, so nothing here shows yet:
/// with one brand there is nothing to choose.
@MainActor @Observable
public final class AdminWorkspace {
    /// One brand's work.
    public struct Desk {
        public let brand: AdminBrand
        public let session: AdminSession
        public let settings: AppSettings
        public let siteTheme: SiteThemeStore

        public init(brand: AdminBrand, session: AdminSession, settings: AppSettings, siteTheme: SiteThemeStore) {
            self.brand = brand
            self.session = session
            self.settings = settings
            self.siteTheme = siteTheme
        }
    }

    static let rememberedKey = "AUNAdminBrand"

    public let brands: [AdminBrand]
    public private(set) var desk: Desk
    public var hasSeveralBrands: Bool { brands.count > 1 }

    private let push: AdminPush
    private let defaults: UserDefaults
    @ObservationIgnored private let makeDesk: (AdminBrand) -> Desk
    /// Desks already opened. One sign-in manager per brand: two would refresh, and so revoke, each other's token.
    @ObservationIgnored private var desks: [String: Desk]

    /// `brands` is never empty (``AdminBrand/all(in:)``). `defaults` is the app's own, where the last brand is kept.
    public init(
        brands: [AdminBrand], push: AdminPush, defaults: UserDefaults = .standard, makeDesk: @escaping (AdminBrand) -> Desk
    ) {
        self.brands = brands
        self.push = push
        self.defaults = defaults
        self.makeDesk = makeDesk
        let remembered = defaults.string(forKey: Self.rememberedKey)
        let first = makeDesk(
            brands.first { $0.id == remembered } ?? brands.first { $0.id == AdminBrand.defaultID } ?? brands[0])
        desk = first
        desks = [first.brand.id: first]
        push.brandID = first.brand.id
        push.hasSeveralBrands = brands.count > 1
        push.openBrand = { [weak self] id in self?.open(id) ?? false }
    }

    /// Opens a brand. It starts locked, as the app does. False for a brand this app does not know.
    @discardableResult
    public func open(_ id: String) -> Bool {
        if id == desk.brand.id { return true }
        guard let brand = brands.first(where: { $0.id == id }) else { return false }
        let next = desks[id] ?? makeDesk(brand)
        desks[id] = next
        push.moved(to: id)
        desk = next
        defaults.set(id, forKey: Self.rememberedKey)
        return true
    }
}
