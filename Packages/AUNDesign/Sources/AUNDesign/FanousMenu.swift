import SwiftUI

/// A menu opened from the header. The header is dark in light mode too, and iOS gives a system menu its button's look:
/// the menu opened dark over a light page, and the system's red measures under 4.5:1 in both modes. On iPhone and iPad
/// this is therefore a popover in the page's own look (`SettingsPopover`); elsewhere it is the system menu.
///
/// It behaves as the menu did: a tap outside, Escape or a choice closes it, and what was chosen happens once it is
/// closed, so a choice can open a sheet. The rows are `FanousMenuButton`, `FanousMenuLink` and `FanousMenuShare`.
public struct FanousMenu<Items: View, Title: View>: View {
    private let items: Items
    private let title: Title
    #if os(iOS)
        @State private var isOpen = false
        @State private var chosen: FanousMenuChoice.Action?
        @State private var anchor = FanousMenuAnchor()
        @AccessibilityFocusState private var isFocused: Bool
    #endif

    public init(@ViewBuilder items: () -> Items, @ViewBuilder label: () -> Title) {
        self.items = items()
        self.title = label()
    }

    public var body: some View {
        #if os(iOS)
            Button {
                isOpen = true
            } label: {
                title
            }
            .background(FanousMenuAnchorView(anchor: anchor))
            .accessibilityFocused($isFocused)
            .popover(isPresented: $isOpen) {
                SettingsPopover { items }
                    .fanousMenuPanel()
                    .environment(
                        \.fanousMenuChoice,
                        FanousMenuChoice { action in
                            chosen = action
                            isOpen = false
                        }
                    )
                    .onDisappear {
                        let action = chosen
                        chosen = nil
                        isFocused = true
                        action?(anchor)
                    }
            }
        #else
            Menu {
                items
            } label: {
                title
            }
        #endif
    }
}

/// A group of rows, under its title when it has one. `divided` draws the line above it: every group but the first.
public struct FanousMenuSection<Items: View>: View {
    private let title: String?
    private let divided: Bool
    private let items: Items

    public init(_ title: String? = nil, divided: Bool = true, @ViewBuilder items: () -> Items) {
        self.title = title
        self.divided = divided
        self.items = items()
    }

    public var body: some View {
        #if os(iOS)
            if divided { Divider() }
            if let title, !title.isEmpty {
                SettingsPopoverRow(title)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityAddTraits(.isHeader)
            }
            items
        #else
            if let title {
                Section(title) { items }
            } else {
                Section { items }
            }
        #endif
    }
}

/// One choice. A destructive one is drawn in the theme's red and, for VoiceOver, says that it asks first.
public struct FanousMenuButton: View {
    @Environment(\.l10n) private var l10n
    #if os(iOS)
        @Environment(\.fanousMenuChoice) private var choice
    #endif
    private let title: String
    private let detail: String?
    private let symbol: String?
    private let isSelected: Bool
    private let role: ButtonRole?
    private let action: @MainActor () -> Void

    /// `detail` is what is chosen now, for a row that leads to a choice.
    public init(
        _ title: String, detail: String? = nil, symbol: String? = nil, isSelected: Bool = false, role: ButtonRole? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.symbol = isSelected ? "checkmark" : symbol
        self.isSelected = isSelected
        self.role = role
        self.action = action
    }

    public var body: some View {
        #if os(iOS)
            Button(role: role) {
                choice { _ in action() }
            } label: {
                SettingsPopoverRow(title, detail: detail, symbol: symbol)
                    .foregroundStyle(role == .destructive ? Fanous.errorText : Fanous.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(role == .destructive ? l10n("menu.destructive.hint") : "")
        #else
            let title = detail.map { "\(title): \($0)" } ?? title
            Button(role: role, action: action) {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
        #endif
    }
}

/// A row that opens a web page.
public struct FanousMenuLink: View {
    #if os(iOS)
        @Environment(\.openURL) private var openURL
    #endif
    private let title: String
    private let symbol: String
    private let destination: URL

    public init(_ title: String, symbol: String, destination: URL) {
        self.title = title
        self.symbol = symbol
        self.destination = destination
    }

    public var body: some View {
        #if os(iOS)
            FanousMenuButton(title, symbol: symbol) { openURL(destination) }
        #else
            Link(destination: destination) { Label(title, systemImage: symbol) }
        #endif
    }
}

#if !os(tvOS)
    /// A row that shares a link. On iPhone and iPad the share sheet opens from the menu's button once the menu is closed.
    public struct FanousMenuShare: View {
        #if os(iOS)
            @Environment(\.fanousMenuChoice) private var choice
        #endif
        private let title: String
        private let url: URL

        public init(_ title: String, url: URL) {
            self.title = title
            self.url = url
        }

        public var body: some View {
            #if os(iOS)
                Button {
                    choice { anchor in anchor.share(url) }
                } label: {
                    SettingsPopoverRow(title, symbol: "square.and.arrow.up")
                }
                .buttonStyle(.plain)
            #else
                ShareLink(item: url) { Label(title, systemImage: "square.and.arrow.up") }
            #endif
        }
    }
#endif

#if os(iOS)
    extension View {
        /// The theme's menu colour behind a popover. Solid: over a bright picture on a dark page, words on the system's glass
        /// fell to 2.96:1.
        public func fanousMenuPanel() -> some View { presentationBackground(Fanous.part(\.menuBg)) }
    }

    /// Closes the menu, then runs what was chosen.
    struct FanousMenuChoice {
        typealias Action = @MainActor (FanousMenuAnchor) -> Void
        var choose: @MainActor (@escaping Action) -> Void = { _ in }

        @MainActor func callAsFunction(_ action: @escaping Action) { choose(action) }
    }

    extension EnvironmentValues {
        @Entry var fanousMenuChoice = FanousMenuChoice()
    }

    /// The menu's button on screen, which the share sheet points at on iPad.
    @MainActor final class FanousMenuAnchor {
        fileprivate weak var view: UIView?

        nonisolated init() {}

        fileprivate func share(_ url: URL) {
            guard let view, var presenter = view.window?.rootViewController else { return }
            while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = view.bounds
            presenter.present(sheet, animated: true)
        }
    }

    private struct FanousMenuAnchorView: UIViewRepresentable {
        let anchor: FanousMenuAnchor

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            anchor.view = view
            return view
        }

        func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
    }
#endif
