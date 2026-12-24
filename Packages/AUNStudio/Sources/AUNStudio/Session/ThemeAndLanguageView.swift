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

/// Light or dark (no "System", owner 2026-11-13) and the app's language, as the viewer's settings menu has them. A choice
/// shows at once, and belongs to the device: signing out or switching account keeps it.
struct ThemeAndLanguageView: View {
    @Environment(\.l10n) private var l10n
    let settings: AppSettings

    var body: some View {
        // A form, not a list: a Mac list leaves an empty band under its first heading.
        Form {
            Section {
                ForEach(AppTheme.allCases, id: \.self) { theme in
                    row(l10n("theme.\(theme.rawValue)"), selected: settings.theme == theme) { settings.theme = theme }
                        .accessibilityIdentifier("theme-\(theme.rawValue)")
                }
            } header: {
                heading("common.theme")
            }
            .studioRows()
            Section {
                ForEach(LanguageChoice.allCases, id: \.self) { choice in
                    row(choice.title(device: settings.deviceLanguage, l10n), selected: settings.languageChoice == choice) {
                        settings.languageChoice = choice
                    }
                    .accessibilityIdentifier("language-\(choice.rawValue)")
                }
            } header: {
                heading("common.language")
            }
            .studioRows()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fanousPage()
        .navigationTitle(l10n("common.themeAndLanguage"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #else
            // Every choice in sight without scrolling.
            .frame(minHeight: 400)
        #endif
    }

    private func heading(_ key: String) -> some View {
        Text(l10n(key)).fanousFont(.label).fanousSectionText()
    }

    private func row(_ title: String, selected: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: FanousScale.spacingMd) {
                Text(title).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                Spacer(minLength: 0)
                Image(systemName: "checkmark").foregroundStyle(Fanous.link).opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
