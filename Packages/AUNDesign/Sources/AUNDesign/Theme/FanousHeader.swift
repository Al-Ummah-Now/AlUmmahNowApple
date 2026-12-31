import SwiftUI

/// The web header (`.aun-header` in `packages/fanous-tokens/nav/aun-nav.css` with the theme's `--m-header` and
/// `--m-header-edge`), so every app bar has the web header's colours, mode for mode. Everything comes from the
/// generated registry: the `header` material, the `headerEdge` shadows and the `nav*` parts. Dark in every mode.
public enum FanousHeader {
    /// The header fill as a `ShapeStyle`, for bars that take a style (navigation bar, window toolbar).
    public static func style(_ theme: FanousTheme) -> AnyShapeStyle {
        let fills = theme.material.header
        guard let top = fills.first else { return AnyShapeStyle(Color(theme.parts.navBg)) }
        switch top {
        case .solid(let color):
            return AnyShapeStyle(Color(color))
        case .linear(let angle, _, let stops):
            let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
            let (start, end) = FanousPaint.linearPoints(angle: angle, in: unit)
            return AnyShapeStyle(
                LinearGradient(
                    gradient: FanousPaint.gradient(stops), startPoint: UnitPoint(x: start.x, y: start.y),
                    endPoint: UnitPoint(x: end.x, y: end.y)))
        case .radial:
            return AnyShapeStyle(Color(theme.parts.navBg))
        }
    }

    /// Height of the edge under the bar: the 1px border plus whatever the theme's header edge casts below it.
    public static func edgeHeight(_ theme: FanousTheme) -> CGFloat { 1 + FanousPaint.bleed(theme.material.headerEdge) }
}

/// The header surface as a view: the `header` material, for custom bars (Mac sidebar head, TV, mockups).
public struct FanousHeaderSurface: View {
    @Environment(\.fanous) private var theme

    public init() {}

    public var body: some View {
        FanousSurface(fills: theme.material.header, shape: .rect)
    }
}

/// The header's bottom edge, drawn under the bar: the `navBorder` line, then the theme's header edge (Fawanees: a 1px
/// gold rule at 66%). A navigation bar clips its own background, so the edge sits just below it instead of inside.
public struct FanousHeaderEdge: View {
    @Environment(\.fanous) private var theme

    public init() {}

    public var body: some View {
        let edge = theme.material.headerEdge
        VStack(spacing: 0) {
            Rectangle().fill(Color(theme.parts.navBorder)).frame(height: 1)
            Canvas { context, size in
                let bar = CGRect(x: 0, y: -400, width: size.width, height: 400)
                FanousPaint.outerShadows(edge, shape: .rect, rect: bar, in: context)
            }
            .frame(height: FanousPaint.bleed(edge))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A control on the header, as the web draws it (`.aun-icon-btn`, `.aun-lang`, `.upload-action`): an outlined pill in
/// `navSearchBorder`, `navText` label, `navIcon` icons, `navHover` when pressed. `.plain` drops the outline, as the
/// account button does.
public struct FanousHeaderButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case pill, icon, plain }
    private let kind: Kind

    public init(_ kind: Kind = .pill) { self.kind = kind }

    public func makeBody(configuration: Configuration) -> some View {
        FanousHeaderButtonBody(kind: kind, configuration: configuration)
    }
}

private struct FanousHeaderButtonBody: View {
    @Environment(\.fanous) private var theme
    @Environment(\.isEnabled) private var enabled
    let kind: FanousHeaderButtonStyle.Kind
    let configuration: ButtonStyleConfiguration

    var body: some View {
        let parts = theme.parts
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .labelStyle(FanousHeaderLabelStyle(icon: Color(parts.navIcon)))
            .foregroundStyle(Color(parts.navText))
            .padding(.horizontal, kind == .pill ? 12 : 0)
            .frame(minWidth: 40, minHeight: 40)
            .background {
                if configuration.isPressed { Capsule().fill(Color(parts.navHover)) }
            }
            .overlay {
                if kind != .plain { Capsule().strokeBorder(Color(parts.navSearchBorder), lineWidth: 1) }
            }
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.6)
    }
}

/// Icon in `navIcon`, title in the label's colour, as on the web header.
private struct FanousHeaderLabelStyle: LabelStyle {
    let icon: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 17, weight: .medium)).foregroundStyle(icon)
            configuration.title
        }
    }
}

/// A screen title on the header, in `navText`.
public struct FanousHeaderTitle: View {
    @Environment(\.fanous) private var theme
    private let text: String
    private let large: Bool

    public init(_ text: String, large: Bool = false) {
        self.text = text
        self.large = large
    }

    public var body: some View {
        Text(text)
            .font(large ? .system(size: 28, weight: .bold) : .headline)
            .foregroundStyle(Color(theme.parts.navText))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Light status bar content over the header, in every mode (Apple #87). The header is dark in light mode too. From
    /// iOS 27 the status bar has its own toolbar placement and no longer follows the navigation bar's colour scheme, so
    /// the time and icons were drawn dark on the navy header; `.statusBar` is Apple's switch for it. Earlier systems
    /// follow the navigation bar's scheme, which `FanousHeaderBar` sets.
    @ViewBuilder fileprivate func lightStatusBar() -> some View {
        #if os(iOS)
            if #available(iOS 27, *) {
                toolbarColorScheme(.dark, for: .statusBar)
            } else {
                self
            }
        #else
            self
        #endif
    }
}

#if os(iOS)
    extension View {
        /// The page below the header's edge. On iOS 26 the glass of the bar's buttons (Back and "Done" too) takes its shade
        /// from a list that reaches up under the bar, not from the bar: in light mode the white bell stood on pale blue,
        /// 1.63:1. There the page starts below the header instead, and the glass is dark as on iOS 27. The bar is
        /// opaque, so nothing that could be seen is lost.
        @ViewBuilder fileprivate func underHeaderEdge() -> some View {
            if #available(iOS 27, *) {
                safeAreaInset(edge: .top, spacing: 0) { edgeAcrossTheScreen }
            } else if #available(iOS 26, *) {
                VStack(spacing: 0) {
                    edgeAcrossTheScreen.background(Fanous.background)
                    self.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                safeAreaInset(edge: .top, spacing: 0) { edgeAcrossTheScreen }
            }
        }

        /// The edge as wide as the bar: with an iPhone on its side the page is inset, and the bar is not (#283).
        private var edgeAcrossTheScreen: some View {
            FanousHeaderEdge().ignoresSafeArea(.container, edges: .horizontal)
        }
    }
#endif

private struct FanousHeaderBar: ViewModifier {
    @Environment(\.fanous) private var theme
    let title: String?

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .toolbarBackground(FanousHeader.style(theme), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .lightStatusBar()
                .toolbar {
                    if let title { ToolbarItem(placement: .principal) { FanousHeaderTitle(title) } }
                }
                .underHeaderEdge()
        #elseif os(macOS)
            content
                .toolbarBackground(FanousHeader.style(theme), for: .windowToolbar)
                .toolbarBackground(.visible, for: .windowToolbar)
                .toolbarColorScheme(.dark, for: .windowToolbar)
                .background(DarkTitlebar(text: NSColor(Color(theme.parts.navText))).frame(width: 0, height: 0))
                .safeAreaInset(edge: .top, spacing: 0) { FanousHeaderEdge() }
        #else
            // Apple TV has no header: the page's own title scrolls (`TVPageTitle`), and an edge would stay over it.
            content
        #endif
    }
}

#if os(macOS)
    /// The header is dark in every mode, so the title bar takes the dark appearance: `toolbarColorScheme` only reaches the
    /// toolbar's text, and in light mode the glass behind the title, the sidebar button and menus stayed white.
    private struct DarkTitlebar: NSViewRepresentable {
        /// The colour of what is typed in the toolbar's search field.
        let text: NSColor

        func makeNSView(context: Context) -> Probe {
            let probe = Probe()
            probe.text = text
            return probe
        }

        func updateNSView(_ nsView: Probe, context: Context) { nsView.text = text }

        final class Probe: NSView {
            var text: NSColor = .labelColor
            private var observer: NSObjectProtocol?

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                // Leaving the window (also on the way out) stops the observation.
                if let observer { NotificationCenter.default.removeObserver(observer) }
                observer = nil
                guard let window else { return }
                Self.apply(to: window, text: text)
                // The title bar is rebuilt when the toolbar changes (Studio's split view mounts after sign-in) and the
                // chosen colour scheme resets appearances, so keep asserting it; it only writes when it differs.
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didUpdateNotification, object: window, queue: .main
                ) { [weak self, weak window] _ in
                    MainActor.assumeIsolated {
                        if let self, let window { Probe.apply(to: window, text: self.text) }
                    }
                }
            }

            // The close button sits in the title bar view; its container also holds the split view's sidebar items
            // (where right-to-left windows put the sidebar button). A sheet has no title bar: SwiftUI draws its toolbar
            // and title in a bar view across the top of the sheet's content, so that view takes the dark appearance.
            @MainActor static func apply(to window: NSWindow, text: NSColor) {
                let bars: [NSView] =
                    if let titlebar = window.standardWindowButton(.closeButton)?.superview {
                        [titlebar.superview ?? titlebar]
                    } else {
                        window.contentView?.subviews.filter {
                            String(describing: type(of: $0)).hasSuffix("GraphicsView") && $0.frame.height < 80
                        } ?? []
                    }
                for bar in bars where bar.appearance?.name != .darkAqua { bar.appearance = NSAppearance(named: .darkAqua) }
                // SwiftUI gives the search field the window's scheme: in light mode the typed text was dark on the dark bar.
                for field in bars.flatMap(searchFields) {
                    if field.appearance?.name != .darkAqua { field.appearance = NSAppearance(named: .darkAqua) }
                    if field.textColor != text { field.textColor = text }
                }
            }

            @MainActor private static func searchFields(in view: NSView) -> [NSSearchField] {
                if let field = view as? NSSearchField { return [field] }
                return view.subviews.flatMap(searchFields)
            }
        }
    }
#endif

extension View {
    /// Puts the web header on this screen's bar: the header gradient behind the bar and the status bar, light bar
    /// content, the border and gold rule under it. `title` draws the screen title in `navText` (the system title
    /// would be plain white).
    public func fanousHeaderBar(title: String? = nil) -> some View { modifier(FanousHeaderBar(title: title)) }
}

extension View {
    /// A List or Form section's header or footer text in the theme's muted colour. The system's secondary grey measures under
    /// 4.5:1 on the cream page in light mode (Apple #107); `textMuted` is checked against the page in every theme.
    public func fanousSectionText() -> some View { foregroundStyle(Fanous.textMuted) }
}

extension View {
    /// Sheets use the page text colour. The main navigation bar uses the theme's separate header text colour.
    public func fanousSheetTitle(_ title: String) -> some View {
        navigationTitle(title)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(title).fanousFont(.label).fontWeight(.semibold)
                        .foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    }
                }
            #endif
    }
}

#if os(iOS)
    extension View {
        /// The bar over a full-screen player: only its buttons, white on the black page, with a light status bar.
        public func fanousPlayerBar() -> some View {
            toolbarBackground(Color.clear, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .lightStatusBar()
        }
    }
#endif
