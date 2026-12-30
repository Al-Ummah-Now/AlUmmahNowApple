import AUNCoreBridge
import SwiftUI

/// The language and its direction for a whole window, also for what the system draws (menus, bars, the Mac window).
struct WindowLanguage: ViewModifier {
    private let language: AppLanguage
    private let brand: AppBrand
    #if os(macOS)
        // A new language waits here for a tenth of a second: the sidebar goes away first (see `TurningSplitView`).
        @State private var wanted: AppLanguage
        @State private var shown: AppLanguage
        @State private var turns = false
    #endif

    init(_ language: AppLanguage, brand: AppBrand) {
        self.language = language
        self.brand = brand
        #if os(macOS)
            _wanted = State(initialValue: language)
            _shown = State(initialValue: language)
        #endif
    }

    func body(content: Content) -> some View {
        #if os(iOS)
            inLanguage(content, language)
                .onAppear { UIKitLayoutDirection.match(language) }
                .onChange(of: language) { _, now in UIKitLayoutDirection.match(now) }
        #elseif os(macOS)
            inLanguage(content, shown)
                .environment(\.windowTurns, turns)
                .onChange(of: language) { _, now in
                    wanted = now
                    Task { await turn() }
                }
        #else
            inLanguage(content, language)
        #endif
    }

    private func inLanguage(_ content: Content, _ language: AppLanguage) -> some View {
        content
            .environment(\.l10n, L10n(language, brand: brand))
            .environment(\.locale, language.locale)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
    }

    #if os(macOS)
        private func turn() async {
            guard !turns else { return }
            await AppKitLayoutDirection.keepingWindowsInPlace { await turnInPlace() }
        }

        private func turnInPlace() async {
            withTransaction(.atOnce) { turns = true }
            await AppKitLayoutDirection.settle()
            // Another language may be picked while this one waits.
            while shown != wanted {
                AppKitLayoutDirection.turn(to: wanted)
                shown = wanted
                await AppKitLayoutDirection.settle()
            }
            withTransaction(.atOnce) { turns = false }
            await AppKitLayoutDirection.settle()
            await AppKitLayoutDirection.layOutToolbars()
        }
    #endif
}

#if os(macOS)
    extension EnvironmentValues {
        /// The window is about to change its direction, or just did: its sidebar is away meanwhile.
        @Entry var windowTurns = false
    }

    extension Transaction {
        static var atOnce: Transaction {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            return transaction
        }
    }
#endif
