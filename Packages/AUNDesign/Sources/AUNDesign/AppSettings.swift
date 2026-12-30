import AUNCoreBridge
import Foundation
import Observation
import SwiftUI

/// Light or dark, the person's choice. There is no "System" option (owner, 2026-11-13): until the person picks one,
/// the app follows the device and stores that mode the first time a window appears.
public enum AppTheme: String, CaseIterable, Sendable {
    case light, dark

    public var colorScheme: ColorScheme {
        switch self {
        case .dark: .dark
        case .light: .light
        }
    }
}

/// The app's language, the person's choice. "Match device" is the default and follows the device's main language; it is
/// never stored, so a first launch does not freeze the device's language as if the person had picked it.
public enum LanguageChoice: String, CaseIterable, Sendable {
    case device, en, ar

    /// The choice that keeps the app in `language`.
    public init(_ language: AppLanguage) { self = language == .ar ? .ar : .en }

    /// The language picked; nil for "Match device".
    public var language: AppLanguage? { AppLanguage(rawValue: rawValue) }

    /// The row's text. "Match device" says which language that is now; the languages keep their own names.
    public func title(device: AppLanguage, _ l10n: L10n) -> String {
        l10n(self == .device ? "language.device.\(device.rawValue)" : "language.\(rawValue)")
    }
}

/// User preferences. Launch arguments such as `-AUNLanguage ar` override them, because they land in UserDefaults.
@MainActor @Observable
public final class AppSettings {
    private let defaults: UserDefaults
    @ObservationIgnored private let preferredLanguages: () -> [String]

    public var languageChoice: LanguageChoice {
        didSet {
            if let picked = languageChoice.language {
                defaults.set(picked.rawValue, forKey: AppLanguage.choiceKey)
            } else {
                defaults.removeObject(forKey: AppLanguage.choiceKey)
            }
        }
    }
    /// What "Match device" means now.
    public private(set) var deviceLanguage: AppLanguage
    /// The language the app shows and asks the server for.
    public var language: AppLanguage { languageChoice.language ?? deviceLanguage }
    /// The language the app is not in, offered by name before sign-in.
    public var otherLanguage: AppLanguage { language == .ar ? .en : .ar }
    public var theme: AppTheme {
        didSet {
            themeChosen = true
            defaults.set(theme.rawValue, forKey: Keys.theme)
        }
    }
    /// False until a mode is stored: the window then follows the device, and ``adoptDeviceScheme(_:)`` stores it.
    public private(set) var themeChosen: Bool
    /// Opt-in diagnostics & crash reports. Always defaults to `false`.
    public var telemetryEnabled: Bool {
        didSet { defaults.set(telemetryEnabled, forKey: Keys.telemetryEnabled) }
    }

    private enum Keys {
        static let theme = "AUNTheme"
        static let telemetryEnabled = "AUNTelemetryEnabled"
    }

    public init(
        defaults: UserDefaults = .standard,
        preferredLanguages: @autoclosure @escaping () -> [String] = Locale.preferredLanguages
    ) {
        self.defaults = defaults
        self.preferredLanguages = preferredLanguages
        languageChoice = defaults.string(forKey: AppLanguage.choiceKey).flatMap(LanguageChoice.init(rawValue:)) ?? .device
        deviceLanguage = AppLanguage.device(preferredLanguages())
        // A stored "system" (older builds) or nothing at all both mean "not chosen yet".
        let stored = defaults.string(forKey: Keys.theme).flatMap(AppTheme.init(rawValue:))
        theme = stored ?? .dark
        themeChosen = stored != nil
        telemetryEnabled = defaults.bool(forKey: Keys.telemetryEnabled)
    }

    /// The device's mode at first launch becomes the stored choice, once.
    public func adoptDeviceScheme(_ scheme: ColorScheme) {
        guard !themeChosen else { return }
        theme = scheme == .dark ? .dark : .light
    }

    /// Reads the device's language again: it can change while the app is open.
    public func refreshDeviceLanguage() {
        let now = AppLanguage.device(preferredLanguages())
        if now != deviceLanguage { deviceLanguage = now }
    }
}

/// Resolves the window theme from the site theme and the colour scheme in effect (system or the person's choice).
private struct FanousThemeRoot: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    let siteTheme: SiteThemeStore
    let settings: AppSettings

    func body(content: Content) -> some View {
        let theme = FanousTheme(siteTheme.id, dark: scheme == .dark)
        content
            .environment(\.fanous, theme)
            .onAppear {
                settings.adoptDeviceScheme(scheme)
                applyHeaderText(theme)
            }
            .onChange(of: theme) { _, now in applyHeaderText(now) }
            .tint(Fanous.link)
            .task { await siteTheme.refresh() }
            .onChange(of: phase) { _, now in
                if now == .active {
                    settings.refreshDeviceLanguage()
                    Task { await siteTheme.refresh() }
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
                    .receive(on: DispatchQueue.main)
            ) { _ in settings.refreshDeviceLanguage() }
    }
}

/// The person's light or dark choice for the window. On iOS it is the window's interface style rather than SwiftUI's
/// `preferredColorScheme`: that preference also decides the status bar style for the whole window and then overrides a
/// screen's own `toolbarColorScheme(.dark, for: .statusBar)`, so the status bar was dark over the navy header in light
/// mode (Apple #87). The window's `overrideUserInterfaceStyle` changes the appearance everywhere in it, sheets and
/// menus included, and leaves the status bar to the screens.
private struct ColorSchemeChoice: ViewModifier {
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        #if os(iOS)
            content.background(WindowInterfaceStyle(scheme: scheme).allowsHitTesting(false).accessibilityHidden(true))
        #else
            content.preferredColorScheme(scheme)
        #endif
    }
}

#if os(iOS)
    private struct WindowInterfaceStyle: UIViewRepresentable {
        let scheme: ColorScheme?

        func makeUIView(context: Context) -> StyleView {
            let view = StyleView()
            view.scheme = scheme
            return view
        }

        func updateUIView(_ view: StyleView, context: Context) { view.scheme = scheme }

        final class StyleView: UIView {
            var scheme: ColorScheme? {
                didSet { apply() }
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                apply()
            }

            private func apply() {
                let style: UIUserInterfaceStyle =
                    switch scheme {
                    case .dark?: .dark
                    case .light?: .light
                    default: .unspecified
                    }
                if window?.overrideUserInterfaceStyle != style { window?.overrideUserInterfaceStyle = style }
            }
        }
    }
#endif

extension View {
    /// Applies language, direction, the site theme and the light or dark mode for a whole window.
    /// `brand`: the one strings name, the app's own unless it is the Admin app.
    public func fanousRoot(_ settings: AppSettings, siteTheme: SiteThemeStore, brand: AppBrand = .current) -> some View {
        modifier(FanousThemeRoot(siteTheme: siteTheme, settings: settings))
            .environment(\.l10n, L10n(settings.language, brand: brand))
            .environment(\.locale, settings.language.locale)
            .environment(\.layoutDirection, settings.language.isRTL ? .rightToLeft : .leftToRight)
            .modifier(ColorSchemeChoice(scheme: settings.themeChosen ? settings.theme.colorScheme : nil))
            .modifier(SystemDirection(language: settings.language))
            // `.never`, not `.hidden`: macOS keeps showing `.hidden` indicators when a mouse is connected.
            .scrollIndicators(AutomationScrollIndicators.hidden ? .never : .automatic)
    }

    /// The window theme for previews and snapshots, without a store.
    public func fanousTheme(_ id: FanousThemeID, dark: Bool) -> some View {
        environment(\.fanous, FanousTheme(id, dark: dark)).tint(Fanous.link)
    }
}

@MainActor private func applyHeaderText(_ theme: FanousTheme) {
    #if os(iOS) || os(tvOS)
        FanousHeaderText.apply(theme)
    #endif
}

/// Keeps what the system draws (menus, bars, the Mac window) in the app language's direction, also after a language change.
private struct SystemDirection: ViewModifier {
    let language: AppLanguage

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .onAppear { UIKitLayoutDirection.match(language) }
                .onChange(of: language) { _, now in UIKitLayoutDirection.match(now) }
        #elseif os(macOS)
            content.onChange(of: language) { _, now in AppKitLayoutDirection.turn(to: now) }
        #else
            content
        #endif
    }
}
