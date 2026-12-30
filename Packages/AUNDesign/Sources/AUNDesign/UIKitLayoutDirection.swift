#if os(iOS)
    import AUNCoreBridge
    import UIKit

    /// UIKit-drawn chrome (menus, the identity menu's rows and check marks, context menus) follows the app's
    /// language, not the system's. SwiftUI's `layoutDirection` mirrors only SwiftUI content; a `Menu` is presented by
    /// UIKit and read its direction from the system language, so in-app Arabic showed left-to-right menus.
    @MainActor public enum UIKitLayoutDirection {
        public static func match(_ language: AppLanguage) {
            current = language
            match(language, in: windows)
            UIKitLists.turnSoon { windows }
            // SwiftUI gives the pages their new direction and titles with its next updates.
            for delay in [0.05, 0.4, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard current == language else { return }
                    match(language, in: windows)
                    windows.compactMap(\.rootViewController).flatMap(bars).forEach(layOutLargeTitle)
                }
            }
        }

        private static var current: AppLanguage?

        /// A large title is drawn in the page, not in its bar, and stays on the side it was made for: the title made anew
        /// is right.
        private static func layOutLargeTitle(of bar: UINavigationBar) {
            guard bar.prefersLargeTitles else { return }
            bar.prefersLargeTitles = false
            bar.layoutIfNeeded()
            bar.prefersLargeTitles = true
            bar.layoutIfNeeded()
        }

        /// Also those of pages behind another tab or a sheet.
        private static func bars(of controller: UIViewController) -> [UINavigationBar] {
            let own = (controller as? UINavigationController).map { [$0.navigationBar] } ?? []
            let sheet = controller.presentedViewController.flatMap { $0.presentingViewController === controller ? $0 : nil }
            return own + (controller.children + [sheet].compactMap { $0 }).flatMap(bars)
        }

        private static var windows: [UIWindow] {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        }

        static func match(_ language: AppLanguage, in windows: [UIWindow]) {
            let direction: UISemanticContentAttribute = language.isRTL ? .forceRightToLeft : .forceLeftToRight
            UIView.appearance().semanticContentAttribute = direction
            UISearchBar.appearance().semanticContentAttribute = direction
            UISearchTextField.appearance().semanticContentAttribute = direction

            // Appearance changes apply when views enter a window. Turn what is already on screen too.
            for window in windows {
                turnBars(in: window, to: direction)
                updateSearchBars(in: window, direction: direction)
                // A sheet's SwiftUI content takes its layout direction from the presentation's traits, not from the
                // root view's environment: without this, sheets laid out left to right in Arabic while their UIKit
                // bars were right to left. Every presentation in the window inherits the window's override.
                window.traitOverrides.layoutDirection = language.isRTL ? .rightToLeft : .leftToRight
            }
        }

        /// A language picked with a page open: the page's bars kept their buttons on the old side until the app started
        /// again. Only the bars: a field for an address has a direction of its own.
        private static func turnBars(in view: UIView, to direction: UISemanticContentAttribute, inBar: Bool = false) {
            let inBar = inBar || view is UINavigationBar || view is UITabBar || view is UIToolbar
            if inBar, view.semanticContentAttribute != direction {
                view.semanticContentAttribute = direction
                view.setNeedsLayout()
            }
            for subview in view.subviews { turnBars(in: subview, to: direction, inBar: inBar) }
        }

        private static func updateSearchBars(in view: UIView, direction: UISemanticContentAttribute) {
            if let searchBar = view as? UISearchBar {
                searchBar.semanticContentAttribute = direction
                let field = searchBar.searchTextField
                field.semanticContentAttribute = direction
                // UITextField already mirrors its leading overlay. UIKit can put the RTL
                // magnifier in the trailing overlay, where it is hidden.
                if direction == .forceRightToLeft, field.leftView == nil, let icon = field.rightView as? UIImageView {
                    field.rightView = nil
                    field.leftView = icon
                    field.leftViewMode = .always
                }
                searchBar.setNeedsLayout()
                field.setNeedsLayout()
                return
            }
            for subview in view.subviews {
                updateSearchBars(in: subview, direction: direction)
            }
        }
    }
#endif

#if os(iOS) || os(tvOS)
    import SwiftUI
    import UIKit

    /// The navigation bar's own titles (inline and large) in the web header's text colour (`navText`), so the system
    /// title on the header matches the web header exactly. Applied per theme and mode by `fanousRoot`. Apple TV has no
    /// header bar: its titles sit on the page, where the system's grey read too faint, so they take the page text
    /// colour (`textPrimary`). So do the titles in a sheet, which has no header behind its bar: `FanousHeaderBar` gives
    /// the header's bar the dark appearance in every mode, and a bar without it follows the page. In light mode those
    /// titles were cream on cream (Apple #263).
    public enum FanousHeaderText {
        @MainActor public static func apply(_ theme: FanousTheme) {
            #if os(tvOS)
                let color = UIColor(Color(theme.colors.textPrimary))
            #else
                let header = UIColor(Color(theme.parts.navText))
                let page = UIColor(Color(theme.colors.textPrimary))
                let color = UIColor { $0.userInterfaceStyle == .dark ? header : page }
            #endif
            let bar = UINavigationBar.appearance()
            bar.titleTextAttributes = [.foregroundColor: color]
            #if os(iOS)
                bar.largeTitleTextAttributes = [.foregroundColor: color]
            #endif
        }
    }
#endif

#if os(iOS)
    import SwiftUI

    extension View {
        /// The system search field on the header (`.searchable`) with the web header's search colours: the
        /// placeholder in `navSearchPlaceholder` and typed text in `navSearchText`. The system placeholder read about
        /// 3.2:1 on the field; the token reads at least 4.5:1 in every theme. Put it on the view that is `.searchable`.
        public func fanousSearchField() -> some View {
            // A zero-size view that takes no touches: a UIKit view behind SwiftUI controls still catches their taps.
            background(FanousSearchFieldStyler().frame(width: 0, height: 0).allowsHitTesting(false))
        }
    }

    /// UIKit draws the search field and has no placeholder colour to set ahead of time: setting `placeholder` (as
    /// SwiftUI does for the prompt) resets it. So, once the field is on screen and again whenever the view updates
    /// (a language or theme change), the field's placeholder is re-set with the token colour.
    private struct FanousSearchFieldStyler: UIViewRepresentable {
        @Environment(\.fanous) private var theme
        @Environment(\.l10n) private var l10n

        func makeUIView(context: Context) -> StylerView {
            let view = StylerView()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: StylerView, context: Context) {
            view.colors = (UIColor(Color(theme.parts.navSearchPlaceholder)), UIColor(Color(theme.parts.navSearchText)))
            // A new language re-sets the prompt, and with it the system colour.
            view.language = l10n.language
            view.restyleSoon()
        }

        final class StylerView: UIView {
            var colors: (placeholder: UIColor, text: UIColor)?
            var language: AppLanguage?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                restyleSoon()
            }

            /// The search field joins the bar after the content appears, so the pass repeats briefly.
            func restyleSoon() {
                for delay in [0.0, 0.3, 1.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.restyle() }
                }
            }

            private func restyle() {
                guard let window, let colors else { return }
                for field in Self.searchFields(in: window) {
                    let prompt = field.attributedPlaceholder?.string ?? field.placeholder ?? ""
                    let current = field.attributedPlaceholder?.attribute(.foregroundColor, at: 0, effectiveRange: nil)
                    if !prompt.isEmpty, (current as? UIColor) != colors.placeholder {
                        field.attributedPlaceholder = NSAttributedString(
                            string: prompt, attributes: [.foregroundColor: colors.placeholder])
                    }
                    field.textColor = colors.text
                }
            }

            private static func searchFields(in view: UIView) -> [UISearchTextField] {
                if let field = view as? UISearchTextField { return [field] }
                return view.subviews.flatMap { searchFields(in: $0) }
            }
        }
    }
#endif
