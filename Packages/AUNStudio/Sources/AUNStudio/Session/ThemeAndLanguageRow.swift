import AUNDesign
import SwiftUI

/// The way to the theme and language in Studio's settings; nothing where the app hands no settings over.
struct ThemeAndLanguageRow: View {
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.l10n) private var l10n

    var body: some View {
        if let settings {
            Section {
                NavigationLink {
                    ThemeAndLanguageView(settings: settings)
                } label: {
                    LabeledContent {
                        Text(l10n("theme.\(settings.theme.rawValue)")).foregroundStyle(Fanous.textSecondary)
                    } label: {
                        Label(l10n("common.themeAndLanguage"), systemImage: "circle.lefthalf.filled")
                            .foregroundStyle(Fanous.textPrimary)
                    }
                    .fanousFont(.body)
                }
                .accessibilityIdentifier("accounts-theme-language")
            }
        }
    }
}

extension View {
    /// The page opened straight from the identity menu, over Studio.
    func themeAndLanguageSheet() -> some View { modifier(ThemeAndLanguageSheetHost()) }
}

private struct ThemeAndLanguageSheetHost: ViewModifier {
    @Environment(StudioWindowState.self) private var window

    func body(content: Content) -> some View {
        @Bindable var window = window
        content.sheet(isPresented: $window.themeShown) { ThemeAndLanguageSheet() }
    }
}

/// The identity menu's way to the theme and language, with the language in use.
struct ThemeAndLanguageMenuItem: View {
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(StudioWindowState.self) private var window
    @Environment(\.l10n) private var l10n

    var body: some View {
        if let settings {
            FanousMenuButton(
                l10n("common.themeAndLanguage"), detail: l10n("language.\(settings.language.rawValue)"),
                symbol: "circle.lefthalf.filled"
            ) { window.themeShown = true }
            .accessibilityIdentifier("identity-theme-language")
        }
    }
}
