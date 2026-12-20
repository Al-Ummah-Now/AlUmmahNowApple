import AUNCoreBridge
import Foundation
import SwiftUI

/// Looks up strings for an explicit language, so the app can switch language without relaunching.
public struct L10n: Sendable {
    public let language: AppLanguage
    /// The brand `{brand}` names: the app's own, or the one open in the Admin app.
    public let brand: AppBrand
    private let bundle: Bundle

    public init(_ language: AppLanguage, brand: AppBrand = .current) {
        self.language = language
        self.brand = brand
        bundle = Bundle.module.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .module
    }

    public func callAsFunction(_ key: String) -> String {
        brand.filled(raw(key), arabic: language == .ar)
    }

    public func callAsFunction(_ key: String, _ arguments: any CVarArg...) -> String {
        // Filled in after formatting, so a name or an argument can't be read as a format.
        String(
            format: raw(key).replacingOccurrences(of: "{brand}", with: Self.slot), locale: language.locale, arguments: arguments
        ).replacingOccurrences(of: Self.slot, with: brand.name(arabic: language == .ar))
    }

    /// Stands for the brand while a format is applied: a private-use character, never in a string or a title.
    private static let slot = "\u{F8FE}"

    /// The string as written. A sentence whose words agree with the brand's name has a second form, `<key>.masculine`.
    private func raw(_ key: String) -> String {
        if brand.arabicGender == .masculine {
            // With an empty fallback Foundation returns the key itself, so look for a value no string has.
            let form = bundle.localizedString(forKey: "\(key).masculine", value: Self.slot, table: nil)
            if form != Self.slot { return form }
        }
        return bundle.localizedString(forKey: key, value: "⟦\(key)⟧", table: nil)
    }

    func containsKey(_ key: String) -> Bool { !self(key).hasPrefix("⟦") }

    /// All keys defined for the language; used by the parity test.
    var allKeys: Set<String> {
        guard let url = bundle.url(forResource: "Localizable", withExtension: "strings"),
            let dictionary = NSDictionary(contentsOf: url) as? [String: String]
        else { return [] }
        return Set(dictionary.keys)
    }
}

extension EnvironmentValues {
    @Entry public var l10n = L10n(.en)
}
