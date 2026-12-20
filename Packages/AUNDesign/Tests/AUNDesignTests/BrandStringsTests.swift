import AUNCoreBridge
import Testing

@testable import AUNDesign

@Suite struct BrandStringsTests {
    private var other: AppBrand {
        var brand = AppBrand.current
        brand.id = "other"
        brand.name = AppBrand.Name(en: "100% Nimbus", ar: "نيمبوس")
        brand.arabicGender = .masculine
        return brand
    }

    @Test func stringsNameTheAppsBrand() {
        #expect(L10n(.en)("studio.name") == "Al Ummah Now Studio")
        #expect(L10n(.ar)("studio.name") == "استوديو الأمة الآن")
        #expect(L10n(.ar)("viewer.terms.intro").contains("أن تبقى الأمة الآن مكانًا"))
    }

    @Test func stringsNameAnotherBrandAndAgreeWithIt() {
        #expect(L10n(.en, brand: other)("app.name") == "100% Nimbus")
        #expect(L10n(.ar, brand: other)("viewer.terms.intro").contains("أن يبقى نيمبوس مكانًا"))
    }

    /// A name is never read as a format, and an argument is never read as the placeholder.
    @Test func aFormatTakesTheNameAsItIs() {
        let text = L10n(.en, brand: other)("notifications.item.channelMovedOutByTeam.msg", "{brand} fans")
        #expect(text == "The 100% Nimbus team moved your channel {brand} fans to another account.")
    }

    @Test(arguments: AppLanguage.allCases) func noStringKeepsThePlaceholder(language: AppLanguage) {
        let l10n = L10n(language, brand: other)
        for key in l10n.allKeys { #expect(!l10n(key).contains("{brand}"), "\(key)") }
    }
}
