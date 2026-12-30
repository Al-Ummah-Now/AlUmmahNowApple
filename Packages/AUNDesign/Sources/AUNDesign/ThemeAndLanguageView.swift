// Apple TV has its choices on its own settings page.
#if !os(tvOS)
    import AUNCoreBridge
    import SwiftUI

    /// Light or dark (no "System", owner 2026-11-13) and the app's language, as the viewer's settings menu has them. A choice
    /// shows at once, and belongs to the device: signing out or switching account keeps it.
    public struct ThemeAndLanguageView: View {
        @Environment(\.l10n) private var l10n
        private let settings: AppSettings

        public init(settings: AppSettings) { self.settings = settings }

        public var body: some View {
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
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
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
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            #if os(macOS)
                .macSheetTitle(l10n("common.themeAndLanguage"))
                // Every choice in sight without scrolling.
                .frame(minHeight: 450)
            #else
                .fanousSheetTitle(l10n("common.themeAndLanguage"))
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
                    Image(systemName: "checkmark").foregroundStyle(Fanous.link)
                        .opacity(selected ? 1 : 0).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    /// The page as a sheet of its own, for the menus that open it directly.
    public struct ThemeAndLanguageSheet: View {
        @Environment(AppSettings.self) private var settings: AppSettings?
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss

        public init() {}

        public var body: some View {
            SheetStack {
                if let settings {
                    ThemeAndLanguageView(settings: settings)
                        .sheetCloseButton(l10n("common.done"), id: "theme-language-done") { dismiss() }
                }
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(macOS)
                .frame(width: 420)
            #endif
        }
    }

    /// The other language under its own name, for the screens before sign-in: one press changes the app at once. The choice
    /// is the device's (`AppSettings`), so it stays after signing in and out.
    public struct LanguageSwitch: View {
        @Environment(AppSettings.self) private var settings: AppSettings?
        @Environment(\.l10n) private var l10n

        public init() {}

        public var body: some View {
            if let settings {
                let other = settings.otherLanguage
                Button {
                    settings.languageChoice = LanguageChoice(other)
                } label: {
                    Label(l10n("language.\(other.rawValue)"), systemImage: "globe")
                }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityLabel(Text(spoken(other)))
                .accessibilityIdentifier("language-switch")
            }
        }

        /// VoiceOver says the name in that language's voice.
        private func spoken(_ language: AppLanguage) -> AttributedString {
            var name = AttributedString(l10n("language.\(language.rawValue)"))
            name.languageIdentifier = language.rawValue
            return name
        }
    }

    extension View {
        /// The language switch in the top corner of a screen before sign-in, in sight whatever the text size.
        public func languageSwitchOnTop() -> some View {
            safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    LanguageSwitch()
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
            }
        }
    }
#endif
