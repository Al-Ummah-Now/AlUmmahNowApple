import AUNCoreBridge
import CoreText
import Foundation
import SwiftUI
import Testing

@testable import AUNDesign

#if os(iOS)
    import UIKit
#endif

@Suite struct DesignTests {
    @Test func enAndArHaveIdenticalKeys() {
        let en = L10n(.en).allKeys
        let ar = L10n(.ar).allKeys
        #expect(!en.isEmpty)
        #expect(en == ar)
    }

    /// AppKit takes a label's direction from its first letter: "OBS أو برنامج" would read left to right, with OBS last.
    /// A right-to-left mark in front keeps the words in order.
    @Test func arabicTextsThatStartWithALatinWordKeepTheArabicOrder() {
        let l10n = L10n(.ar)
        let turned = l10n.allKeys.filter { key in
            let letters = l10n(key).unicodeScalars.filter {
                $0.properties.isAlphabetic || "\u{200F}%{".unicodeScalars.contains($0)
            }
            guard let first = letters.first, first.isASCII, first != "%", first != "{" else { return false }
            return letters.contains { ("\u{0621}"..."\u{064A}").contains($0) }
        }
        #expect(turned.isEmpty, "\(turned.sorted())")
    }

    @Test func profileCreateStringsHaveEnAndArParity() {
        let keys = [
            "profile.create.title",
            "profile.create.subtitle",
            "profile.create.displayNameLabel",
            "profile.create.displayNamePlaceholder",
            "profile.create.displayNameHint",
            "profile.create.submit",
            "profile.create.submitting",
            "profile.create.validation.displayNameRequired",
            "profile.create.error.offline",
            "profile.create.error.failed",
        ]
        for language in AppLanguage.allCases {
            let l10n = L10n(language)
            for key in keys {
                let value = l10n(key)
                #expect(!value.isEmpty && !value.hasPrefix("⟦") && !value.contains("{brand}"), "\(language) \(key)")
            }
        }
        #expect(L10n(.en)("profile.create.title") != L10n(.ar)("profile.create.title"))
    }

    @Test func looksUpByExplicitLanguage() {
        #expect(L10n(.en)("home.title") == "Home")
        #expect(L10n(.ar)("home.title") == "الرئيسية")
    }

    @Test func missingKeysAreVisible() {
        #expect(L10n(.en)("nope") == "⟦nope⟧")
    }

    #if os(iOS)
        @MainActor @Test func anExistingSearchBarFollowsLanguageChanges() {
            let window = UIWindow()
            let container = UIView()
            let searchBar = UISearchBar()
            window.addSubview(container)
            container.addSubview(searchBar)
            defer { UIKitLayoutDirection.match(.en, in: [window]) }

            UIKitLayoutDirection.match(.ar, in: [window])
            #expect(searchBar.effectiveUserInterfaceLayoutDirection == .rightToLeft)
            #expect(searchBar.searchTextField.effectiveUserInterfaceLayoutDirection == .rightToLeft)

            UIKitLayoutDirection.match(.en, in: [window])
            #expect(searchBar.effectiveUserInterfaceLayoutDirection == .leftToRight)
            #expect(searchBar.searchTextField.effectiveUserInterfaceLayoutDirection == .leftToRight)
        }

        /// A header's bar is always dark. A sheet's bar has the page behind it, and its title was cream on cream (#263).
        @MainActor @Test(arguments: everyTheme) func aBarTitleReadsOnTheHeaderAndOnASheet(_ theme: FanousTheme) throws {
            FanousHeaderText.apply(theme)
            let title = try #require(UINavigationBar.appearance().titleTextAttributes?[.foregroundColor] as? UIColor)
            let sheet = UITraitCollection(userInterfaceStyle: theme.isDark ? .dark : .light)
            #expect(try contrast(title.resolvedColor(with: sheet), theme.colors.background) >= 4.5, "\(theme.id) sheet")
            // The Admin app's review queue is a system list: its large title lies on the system's grey (#277).
            let large = try #require(UINavigationBar.appearance().largeTitleTextAttributes?[.foregroundColor] as? UIColor)
            let list = try rgba(UIColor.systemGroupedBackground.resolvedColor(with: sheet))
            #expect(try contrast(large.resolvedColor(with: sheet), list) >= 4.5, "\(theme.id) list")
            let header = title.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
            #expect(header == UIColor(Color(theme.parts.navText)).resolvedColor(with: .current), "\(theme.id) header")
        }

        private func contrast(_ color: UIColor, _ background: FanousRGBA) throws -> Double {
            try rgba(color).contrast(with: background)
        }

        private func rgba(_ color: UIColor) throws -> FanousRGBA {
            var (red, green, blue, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
            try #require(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            return FanousRGBA([red, green, blue].reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) })
        }

        /// Escape on a hardware keyboard closes the header menu and the settings popover.
        @MainActor @Test func escapeClosesAPopover() throws {
            var closed = 0
            let listener = SettingsPopoverEscapeKey.Listener { closed += 1 }
            #expect(listener.canBecomeFirstResponder)
            let command = try #require(listener.keyCommands?.first)
            #expect(command.input == UIKeyCommand.inputEscape)
            #expect(command.modifierFlags.isEmpty)
            listener.perform(try #require(command.action))
            #expect(closed == 1)
        }

        /// In Arabic every field is right to left, and "@huda" showed as "huda@" while it was typed.
        @MainActor @Test func aHandleReadsLeftToRightAndOtherFieldsAreLeftAlone() {
            let handle = UITextField()
            handle.accessibilityIdentifier = "handle"
            let name = UITextField()
            name.accessibilityIdentifier = "name"
            for field in [handle, name] {
                field.semanticContentAttribute = .forceRightToLeft
                // As the Arabic keyboard leaves it.
                field.text = "@hu"
                field.setBaseWritingDirection(.rightToLeft, for: all(field))
                HandleField.readLeftToRight(field, identifier: "handle")
            }
            #expect(handle.effectiveUserInterfaceLayoutDirection == .leftToRight)
            #expect(name.effectiveUserInterfaceLayoutDirection == .rightToLeft)
            #expect(handle.baseWritingDirection(for: handle.beginningOfDocument, in: .forward) == .leftToRight)
            #expect(name.baseWritingDirection(for: name.beginningOfDocument, in: .forward) == .rightToLeft)
        }

        @MainActor private func all(_ field: UITextField) -> UITextRange {
            field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)!
        }

        /// Sheets read their direction from the window's traits: the app's language sets it, whatever the system's.
        @MainActor @Test func theWindowsTraitsCarryTheAppLanguagesDirectionToSheets() {
            // Presentations take the window's traits; an off-screen window does not push them to children at once,
            // so the window itself is checked (the review frames show the sheets).
            let window = UIWindow()
            defer { UIKitLayoutDirection.match(.en, in: [window]) }

            UIKitLayoutDirection.match(.ar, in: [window])
            #expect(window.traitOverrides.layoutDirection == .rightToLeft)
            #expect(window.traitCollection.layoutDirection == .rightToLeft)

            UIKitLayoutDirection.match(.en, in: [window])
            #expect(window.traitCollection.layoutDirection == .leftToRight)
        }
    #endif

    /// Every view that reads the theme holds it, and the views around it hold that view. With the tokens inside (12 KB)
    /// the home hero used up the 1 MB stack of an iPhone's main thread, and the app stopped as it opened.
    @Test func aThemeIsSmallEnoughToHoldInEveryView() {
        #expect(MemoryLayout<FanousTheme>.size <= 16)
    }

    static let everyTheme = FanousThemeID.allCases.flatMap { [FanousTheme($0, dark: false), FanousTheme($0, dark: true)] }

    @Test(arguments: everyTheme)
    func everySiteThemeMeetsWCAGAA(_ theme: FanousTheme) {
        let c = theme.colors
        let label = "\(theme.id) dark=\(theme.isDark)"
        let roles = [
            (c.textPrimary, "textPrimary"), (c.textSecondary, "textSecondary"), (c.link, "link"), (c.errorText, "errorText"),
        ]
        for (text, name) in roles {
            #expect(text.contrast(with: c.background) >= 4.5, "\(label) \(name) on background")
            #expect(text.contrast(with: c.surface) >= 4.5, "\(label) \(name) on surface")
        }
        #expect(c.textMuted.contrast(with: c.background) >= 4.5, "\(label) textMuted on background")
        #expect(c.onPrimary.contrast(with: c.primary) >= 4.5, "\(label) onPrimary")
        #expect(theme.parts.buttonDestructiveText.contrast(with: theme.parts.buttonDestructiveBg) >= 4.5, "\(label) badge")
    }

    /// The header menu is solid, so its words read the same over any page. Its red row was 1.93:1 on the system's menu.
    @Test(arguments: everyTheme)
    func headerMenuTextPassesOnItsPanel(_ theme: FanousTheme) {
        let panel = theme.parts.menuBg
        #expect(panel.alpha == 1, "\(theme.id) dark=\(theme.isDark)")
        for text in [theme.colors.textPrimary, theme.colors.textSecondary, theme.colors.errorText] {
            #expect(text.contrast(with: panel) >= 4.5, "\(theme.id) dark=\(theme.isDark)")
        }
    }

    /// A person without a photo: the letter reads, and its circle is not the card's own white.
    @Test(arguments: everyTheme)
    func anInitialStandsInACircleThatShows(_ theme: FanousTheme) {
        #expect(theme.initialText.contrast(with: theme.initialFill) >= 4.5, "\(theme.id) dark=\(theme.isDark)")
        #expect(theme.initialFill.alpha == 1)
        #expect(theme.initialFill.contrast(with: theme.colors.surface) >= 1.1, "\(theme.id) dark=\(theme.isDark)")
        for ground in [theme.colors.surface, theme.colors.background] {
            #expect(theme.initialEdge.contrast(with: ground) >= 3, "\(theme.id) dark=\(theme.isDark)")
        }
    }

    @Test(arguments: everyTheme)
    func goldPrimaryActionTextPassesOnEveryStopOfThePrimaryMaterial(_ theme: FanousTheme) {
        let text = theme.parts.buttonPrimaryText
        for fills in [theme.material.primary, theme.material.primaryHover, theme.material.primaryPress] {
            for fill in fills {
                let colors: [FanousRGBA]
                switch fill {
                case .solid(let color): colors = [color]
                case .linear(_, _, let stops), .radial(_, _, _, _, let stops): colors = stops.map(\.color)
                }
                for color in colors {
                    #expect(text.contrast(with: color.over(theme.colors.background)) >= 7, "\(theme.id) dark=\(theme.isDark)")
                }
            }
        }
    }

    /// Apple TV: the words of the row the remote is on, and the ring that shows which it is.
    @Test(arguments: everyTheme)
    func theFocusedRowOfAListCanBeRead(_ theme: FanousTheme) {
        let focused = TVRowColors.focusedGround(theme)
        #expect(focused.alpha == 1, "\(theme.id) dark=\(theme.isDark)")
        for text in TVRowColors.texts(theme) {
            let ratio = text.contrast(with: focused)
            #expect(ratio >= 4.5, "\(theme.id) dark=\(theme.isDark): \(ratio)")
        }
        for ground in [theme.colors.background, focused] {
            let ratio = TVRowColors.ring(theme).over(ground).contrast(with: ground)
            #expect(ratio >= 3, "\(theme.id) dark=\(theme.isDark) ring: \(ratio)")
        }
    }

    @Test func fallbackIsFawanees() {
        #expect(FanousThemeID.fallback == .fawanees)
        #expect(FanousThemeID(siteValue: nil) == .fawanees)
        #expect(FanousThemeID(siteValue: "retro") == .fawanees)
        #expect(FanousThemeID(siteValue: "zujaj") == .zujaj)
    }

    @Test func themesKeepTheirOwnTypeface() {
        #expect(FanousTypeface.family(FanousThemeID.nahas.tokens.font.latin) == "Source Serif 4")
        #expect(FanousTypeface.family(FanousThemeID.nahas.tokens.font.arabic) == "Amiri")
        #expect(FanousTypeface.family(FanousThemeID.zujaj.tokens.font.arabic) == "Noto Kufi Arabic")
        #expect(FanousTypeface.family(FanousThemeID.fawanees.tokens.font.latin) == nil)
    }

    /// The system face does not scale a fixed size by itself, so it takes Dynamic Type's factor; a bundled face scales
    /// through `relativeTo` and must not take it too (that would scale it twice).
    @Test(arguments: everyTheme, [false, true])
    func theScaleGoesToTheSystemFaceOnly(_ theme: FanousTheme, arabic: Bool) {
        for role in FanousTextRole.allCases {
            let style = role.style(arabic: arabic)
            let family = FanousTypeface.family(arabic ? theme.tokens.font.arabic : theme.tokens.font.latin)
            let doubled = theme.font(role, arabic: arabic, scale: 2)
            let plain = theme.font(role, arabic: arabic)
            if family == nil {
                #expect(doubled == .system(size: style.size * 2, weight: FanousTypeface.weight(style.weight)))
                #expect(plain == .system(size: style.size, weight: FanousTypeface.weight(style.weight)))
            } else {
                #expect(doubled == plain, "\(theme.id) \(role) arabic=\(arabic): a bundled face is not scaled twice")
            }
        }
    }

    /// `fanousPrompt` draws placeholders in `formPlaceholder` on the raised field surface (#107): readable in every theme
    /// and mode.
    @Test(arguments: everyTheme)
    func placeholdersMeetWCAGAAOnTheFieldSurface(_ theme: FanousTheme) {
        let ratio = theme.parts.formPlaceholder.contrast(with: theme.colors.surfaceRaised)
        #expect(ratio >= 4.5, "\(theme.id) dark=\(theme.isDark): \(ratio)")
    }

    @Test(arguments: everyTheme)
    func selectedHeaderNavigationTextMeetsWCAGAA(_ theme: FanousTheme) {
        let parts = theme.parts
        #expect(parts.navActiveText.contrast(with: parts.navBg) >= 4.5)
        #expect(parts.navActiveText.contrast(with: parts.navActiveBg.over(parts.navBg)) >= 4.5)
    }

    @Test func bundledFontsRegister() throws {
        FanousTypeface.register()
        let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        #expect(urls.count == 5)
    }

    /// Text views ask for their line spacing on every body pass; the font lookup behind it must run once per style,
    /// or a screen of text keeps the main thread busy for seconds at launch and after a language change.
    @Test(.serialized, arguments: [nil, "Source Serif 4", "Amiri", "Noto Kufi Arabic", "Inter"] as [String?])
    func lineSpacingIsMeasuredOncePerStyle(_ family: String?) {
        let style = FanousTypeStyle(size: 17.25, weight: 400, lineHeight: 1.61, letterSpacing: 0)
        let first = FanousTypeface.extraLeading(family: family, style: style)
        let measured = FanousTypeface.measuredLeadings
        for _ in 0..<500 { #expect(FanousTypeface.extraLeading(family: family, style: style) == first) }
        #expect(FanousTypeface.measuredLeadings == measured)
        #expect(first >= 0 && first < style.size)
    }

    @Test(arguments: FanousThemeID.allCases)
    func lineBoxesFitBothScriptsOfTheTheme(_ id: FanousThemeID) {
        let theme = FanousTheme(id, dark: false)
        for role in FanousTextRole.allCases {
            let box = theme.lineBox(role)
            for arabic in [false, true] {
                let style = role.style(arabic: arabic)
                let family = FanousTypeface.family(arabic ? theme.tokens.font.arabic : theme.tokens.font.latin)
                // Room for the scale's line and for the face's own, whichever is taller, in either language.
                #expect(box >= style.size * style.lineHeight, "\(id) \(role) arabic: \(arabic)")
                #expect(box >= FanousTypeface.drawnLine(family: family, style: style), "\(id) \(role) arabic: \(arabic)")
            }
            #expect(box == box.rounded(.up))
        }
    }

    @Test(arguments: ["Source Serif 4", "Amiri", "Noto Kufi Arabic", "Inter"])
    func lineSpacingUsesTheBundledFace(_ family: String) {
        FanousTypeface.register()
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 17, nil)
        #expect(CTFontCopyFamilyName(font) as String == family)
    }

    @Test func linearGradientsFollowTheCSSGradientLine() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let down = FanousPaint.linearPoints(angle: 180, in: rect)
        #expect(abs(down.start.y) < 0.001 && abs(down.end.y - 100) < 0.001 && abs(down.start.x - 100) < 0.001)
        let end = FanousPaint.linearPoints(angle: 90, in: rect)
        #expect(abs(end.start.x) < 0.001 && abs(end.end.x - 200) < 0.001)
        // 45deg reaches the corners: half-length is (w·sin + h·cos) / 2.
        let diag = FanousPaint.linearPoints(angle: 45, in: rect)
        #expect(abs(hypot(diag.end.x - diag.start.x, diag.end.y - diag.start.y) - 150 * 2.squareRoot()) < 0.001)
    }

    @Test func radialExtentsFollowCSS() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let c = CGPoint(x: 50, y: 50)
        #expect(FanousPaint.radialRadii(circle: true, extent: .closestSide, center: c, in: rect) == (50, 50))
        #expect(FanousPaint.radialRadii(circle: false, extent: .farthestSide, center: c, in: rect) == (150, 50))
        let corner = FanousPaint.radialRadii(circle: true, extent: .farthestCorner, center: c, in: rect)
        #expect(abs(corner.0 - hypot(150, 50)) < 0.001)
        #expect(FanousPaint.radialRadii(circle: false, extent: .radii(0.5, 0.25), center: c, in: rect) == (100, 25))
    }

    @Test func durationUsesLocaleDigits() {
        #expect(DisplayFormat.duration(75, .en) == "1:15")
        #expect(DisplayFormat.duration(3661, .en) == "1:01:01")
        #expect(DisplayFormat.duration(75, .ar) == "١:١٥")
    }

    @MainActor
    @Test(arguments: [
        (["ar-SA", "en"], AppLanguage.ar), (["ar"], .ar), (["en-GB"], .en), (["fr", "en", "ar"], .en), (["fr", "ar"], .en),
        (["fr"], .en), (["ur"], .en), ([], .en),
    ])
    func matchesTheDevicesMainLanguageUntilOneIsPicked(_ preferred: [String], _ expected: AppLanguage) throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let settings = AppSettings(defaults: defaults, preferredLanguages: preferred)
        #expect(settings.languageChoice == .device)
        #expect(settings.language == expected)
        // The first launch stores nothing, so the device's language is never taken for the person's choice.
        #expect(defaults.string(forKey: "AUNLanguage") == nil)
    }

    @MainActor @Test func matchDeviceFollowsTheDeviceAndAPickStays() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var device = ["en-US"]
        let settings = AppSettings(defaults: defaults, preferredLanguages: device)
        #expect(settings.language == .en)
        device = ["ar-EG", "en"]
        settings.refreshDeviceLanguage()
        #expect(settings.language == .ar)
        settings.languageChoice = .en
        #expect(settings.language == .en && defaults.string(forKey: "AUNLanguage") == "en")
        settings.refreshDeviceLanguage()
        #expect(settings.language == .en)
        settings.languageChoice = .device
        #expect(settings.language == .ar && defaults.string(forKey: "AUNLanguage") == nil)
    }

    @Test func matchDeviceSaysWhatItMeansNow() {
        #expect(LanguageChoice.allCases == [.device, .en, .ar])
        #expect(LanguageChoice.device.title(device: .en, L10n(.en)) == "Match device (English)")
        #expect(LanguageChoice.device.title(device: .ar, L10n(.en)) == "Match device (Arabic)")
        #expect(LanguageChoice.device.title(device: .en, L10n(.ar)) == "مطابقة الجهاز (الإنجليزية)")
        #expect(LanguageChoice.device.title(device: .ar, L10n(.ar)) == "مطابقة الجهاز (العربية)")
        #expect(LanguageChoice.en.title(device: .ar, L10n(.ar)) == "English")
        #expect(LanguageChoice.ar.title(device: .en, L10n(.en)) == "العربية")
    }

    /// The switch before sign-in: always the language the app is not in, and picking it stores it for the device.
    @MainActor @Test(arguments: [(["en-GB"], AppLanguage.ar), (["ar-EG"], .en)])
    func offersTheOtherLanguage(_ preferred: [String], _ other: AppLanguage) throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let settings = AppSettings(defaults: defaults, preferredLanguages: preferred)
        #expect(settings.otherLanguage == other)
        settings.languageChoice = LanguageChoice(other)
        #expect(settings.language == other && settings.otherLanguage != other)
        #expect(defaults.string(forKey: "AUNLanguage") == other.rawValue)
        // Under its own name in both languages.
        #expect(L10n(.en)("language.\(other.rawValue)") == L10n(.ar)("language.\(other.rawValue)"))
    }

    @MainActor @Test func persistsLanguage() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let settings = AppSettings(defaults: defaults, preferredLanguages: ["en"])
        settings.languageChoice = .ar
        let next = AppSettings(defaults: defaults, preferredLanguages: ["en"])
        #expect(next.language == .ar && next.languageChoice == .ar)
    }

    /// Owner 2026-11-13: Light or Dark only. Until a choice is stored the window follows the device, then keeps it.
    @MainActor @Test func modeIsLightOrDarkAndFirstLaunchAdoptsTheDevice() throws {
        #expect(AppTheme.allCases == [.light, .dark])
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let fresh = AppSettings(defaults: defaults, preferredLanguages: ["en"])
        #expect(!fresh.themeChosen)
        fresh.adoptDeviceScheme(.light)
        #expect(fresh.themeChosen && fresh.theme == .light)
        fresh.adoptDeviceScheme(.dark)
        #expect(fresh.theme == .light)
        #expect(AppSettings(defaults: defaults, preferredLanguages: ["en"]).theme == .light)
    }

    @MainActor @Test func aStoredSystemModeCountsAsNotChosen() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        defaults.set("system", forKey: "AUNTheme")
        let settings = AppSettings(defaults: defaults, preferredLanguages: ["en"])
        #expect(!settings.themeChosen)
        settings.adoptDeviceScheme(.dark)
        #expect(settings.theme == .dark && defaults.string(forKey: "AUNTheme") == "dark")
    }

    /// The app header is the web Fawanees header (apps/web materials.css --m-header, --m-header-edge; nav tokens).
    @Test(arguments: [false, true]) func fawaneesHeaderIsTheWebHeader(_ dark: Bool) {
        let theme = FanousTheme(.fawanees, dark: dark)
        let (end, mid): (UInt32, UInt32) = dark ? (0x0B1D2A, 0x30342D) : (0x0E2B3D, 0x33403D)
        guard case .linear(let angle, _, let stops) = theme.material.header.first else {
            Issue.record("header is not a gradient")
            return
        }
        #expect(angle == 90)
        #expect(stops.map(\.color) == [FanousRGBA(end), FanousRGBA(mid), FanousRGBA(end)])
        #expect(theme.parts.navBg == FanousRGBA(end))
        #expect(theme.parts.navBorder == FanousRGBA(0x184456))
        #expect(theme.parts.navText == FanousRGBA(dark ? 0xF7F1E8 : 0xFBEFD0))
        #expect(theme.parts.navIcon == FanousRGBA(dark ? 0xD6DFE2 : 0xF5CF92))
        #expect(theme.material.headerEdge.map(\.color) == [FanousRGBA(0xF4AE3A, 0.66)])
        #expect(FanousHeader.edgeHeight(theme) == 2)
    }

    /// List dates stay short so they fit their own column: no year in the current year.
    @Test func shortDayDropsTheCurrentYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 12)))
        let later = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 12)))
        #expect(DisplayFormat.shortDay(date, .en, now: date, calendar: calendar) == "Nov 6")
        #expect(DisplayFormat.shortDay(date, .en, now: later, calendar: calendar) == "Nov 6, 2026")
        #expect(!DisplayFormat.shortDay(date, .ar, now: date, calendar: calendar).contains("6"))
        // No comma before the year in Arabic: rows join values with «، », so it would read as two values.
        let arabic = DisplayFormat.shortDay(date, .ar, now: later, calendar: calendar)
        #expect(arabic.contains("٢٠٢٦") && arabic.contains("نوفمبر") && !arabic.contains("،"))
    }

    /// The light page is the web's cream, with no gold wash over it (the old iPad yellow).
    @Test func fawaneesLightPageIsTheWebBackground() {
        let theme = FanousTheme(.fawanees, dark: false)
        #expect(theme.material.page == [.solid(FanousRGBA(0xF3EEE5))])
    }
}
