import AUNCoreBridge
import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// Remote thumbnail in the theme's large radius with the web's hairline ring; `lifted` adds the focus and press edge.
public struct ThumbnailImage: View {
    @Environment(\.fanous) private var theme
    private let url: URL?
    private let lifted: Bool
    private let corners: CGFloat?
    private let aspectRatio: CGFloat

    /// `corners` overrides the theme's large radius (0 for art that fills a card edge to edge).
    public init(url: URL?, lifted: Bool = false, corners: CGFloat? = nil, aspectRatio: CGFloat = 16 / 9) {
        self.url = url
        self.lifted = lifted
        self.corners = corners
        self.aspectRatio = aspectRatio
    }

    public var body: some View {
        let shape = FanousShape.rounded(corners ?? theme.radius.lg)
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .background(Fanous.surfaceRaised)
            .overlay { FanousMotif(.loader).frame(width: 40, height: 40).opacity(0.35) }
            .overlay {
                if let local = LocalImage.load(url) {
                    local.resizable().scaledToFill()
                } else if let url {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase { image.resizable().scaledToFill() }
                    }
                }
            }
            .clipShape(shape)
            .overlay { if corners != 0 { shape.stroke(Color(theme.colors.divider).opacity(0.6), lineWidth: 1) } }
            .background { FanousSurface(fills: [], shadows: lifted ? theme.material.thumbEdge : [], shape: shape) }
    }
}

/// A file on this device (bundled art, a picked video's poster) drawn in the first frame, where `AsyncImage` would
/// leave the frame empty until a later pass.
/// Decoded once per file.
public enum LocalImage {
    #if canImport(UIKit)
        private typealias Platform = UIImage
    #elseif canImport(AppKit)
        private typealias Platform = NSImage
    #endif
    nonisolated(unsafe) private static let cache = NSCache<NSURL, Platform>()

    public static func load(_ url: URL?) -> Image? {
        guard let url, url.isFileURL else { return nil }
        if let image = cache.object(forKey: url as NSURL) { return image.swiftUI }
        #if canImport(UIKit)
            guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        #else
            guard let image = NSImage(contentsOf: url) else { return nil }
        #endif
        cache.setObject(image, forKey: url as NSURL)
        return image.swiftUI
    }
}

#if canImport(UIKit)
    extension UIImage {
        fileprivate var swiftUI: Image { Image(uiImage: self) }
    }
#elseif canImport(AppKit)
    extension NSImage {
        fileprivate var swiftUI: Image { Image(nsImage: self) }
    }
#endif

/// The duration badge on a thumbnail.
public struct DurationBadge: View {
    @Environment(\.fanous) private var theme
    private let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(Fanous.part(\.badgeDurationText))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Fanous.part(\.badgeDurationBg), in: FanousShape.rounded(theme.radius.sm))
            .environment(\.layoutDirection, .leftToRight)
    }
}

/// Button kinds of the web (`.b-primary`, `.b-secondary`, `.b-ghost`), with their materials and pressed states.
public struct FanousButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case primary, secondary, ghost }
    /// `tenFoot` sizes a page's main action for Apple TV, as large as the system's focusable pills (a row's bordered
    /// buttons, the channel tabs), with their text size. Elsewhere it is the regular size.
    public enum Size: Sendable { case regular, tenFoot }
    private let kind: Kind
    private let textRole: FanousTextRole
    private let size: Size

    public init(_ kind: Kind, textRole: FanousTextRole = .label, size: Size = .regular) {
        self.kind = kind
        self.textRole = textRole
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        #if os(tvOS)
            let tenFoot = size == .tenFoot
        #else
            let tenFoot = false
        #endif
        return FanousButtonBody(kind: kind, textRole: textRole, tenFoot: tenFoot, configuration: configuration)
    }
}

private struct FanousButtonBody: View {
    @Environment(\.fanous) private var theme
    @Environment(\.isEnabled) private var enabled
    #if os(tvOS)
        @Environment(\.isFocused) private var focused
    #endif
    let kind: FanousButtonStyle.Kind
    let textRole: FanousTextRole
    let tenFoot: Bool
    let configuration: ButtonStyleConfiguration

    var body: some View {
        let pressed = configuration.isPressed
        let shape = FanousShape.rounded(theme.radius.pill)
        let parts = theme.parts
        buttonFont(configuration.label)
            .fontWeight(.semibold)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Color(text(parts)))
            .padding(.horizontal, tenFoot ? 36 : 18)
            .frame(minHeight: tenFoot ? 70 : 44)
            .background { surface(shape, pressed: pressed) }
            .overlay { shape.strokeBorder(Color(border(parts)), lineWidth: kind == .ghost ? 0 : 1) }
            .contentShape(shape)
            .offset(y: pressed && kind == .primary ? 1 : 0)
            .opacity(enabled ? 1 : 0.55)
            .animation(.easeOut(duration: FanousScale.durationFast), value: pressed)
            #if os(tvOS)
                .tvFocus(focused, shape)
            #endif
    }

    /// The ten-foot size takes the system's TV body text, as the system's focusable pills beside it do.
    @ViewBuilder private func buttonFont(_ label: ButtonStyleConfiguration.Label) -> some View {
        if tenFoot { label.font(.body) } else { label.fanousFont(textRole) }
    }

    @ViewBuilder private func surface(_ shape: FanousShape, pressed: Bool) -> some View {
        switch kind {
        case .primary: FanousSurfaceKind(kind: pressed ? .primaryPress : .primary, shape: shape)
        case .secondary: FanousSurfaceKind(kind: pressed ? .hover : .card, shape: shape, borderless: true)
        case .ghost: if pressed { FanousSurfaceKind(kind: .hover, shape: shape) }
        }
    }

    private func text(_ parts: FanousParts) -> FanousRGBA {
        switch kind {
        case .primary: parts.buttonPrimaryText
        case .secondary: parts.buttonSecondaryText
        case .ghost: parts.buttonGhostText
        }
    }

    private func border(_ parts: FanousParts) -> FanousRGBA {
        switch kind {
        case .primary: parts.buttonPrimaryBorder
        case .secondary: parts.buttonSecondaryBorder
        case .ghost: parts.buttonGhostBorder
        }
    }
}

#if os(tvOS)
    extension View {
        /// The theme's focus ring, for what the remote is on: a style of our own has no focus look of the system's.
        fileprivate func tvFocus(_ focused: Bool, _ shape: FanousShape) -> some View {
            overlay {
                if focused { shape.strokeBorder(Fanous.part(\.buttonSecondaryFocus), lineWidth: 5).padding(-9) }
            }
            .scaleEffect(focused ? 1.05 : 1)
            .animation(.easeOut(duration: FanousScale.durationFast), value: focused)
        }
    }
#endif

/// A circular icon button (`.b` icon form): ghost at rest, the hover material when pressed.
public struct FanousIconButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Fanous.part(\.buttonIconText))
            .frame(width: 44, height: 44)
            .background { if configuration.isPressed { FanousSurfaceKind(kind: .hover, shape: .circle) } }
            .contentShape(Circle())
    }
}

/// A material from the window's theme, as a view.
public struct FanousSurfaceKind: View {
    @Environment(\.fanous) private var theme
    let kind: FanousMaterialKind
    let shape: FanousShape
    var borderless = false

    public init(kind: FanousMaterialKind, shape: FanousShape, borderless: Bool = false) {
        self.kind = kind
        self.shape = shape
        self.borderless = borderless
    }

    public var body: some View {
        let recipe = kind.recipe(theme)
        FanousSurface(
            fills: recipe.fills, border: borderless ? [] : recipe.border, shadows: recipe.shadows, shape: shape,
            blur: kind.blurs ? theme.tokens.blur : nil)
    }
}

/// The theme's motif, resolved for the mode: the loader lantern, the page pattern or the sign-in header.
public struct FanousMotif: View {
    public enum Asset: String, Sendable { case loader, pattern, authHeader }
    @Environment(\.fanous) private var theme
    private let asset: Asset

    public init(_ asset: Asset) { self.asset = asset }

    public static func name(_ asset: Asset, theme: FanousTheme) -> String {
        "fanous-\(theme.id.rawValue)-\(asset.rawValue)-\(theme.isDark ? "dark" : "light")"
    }

    public static func exists(_ asset: Asset, theme: FanousTheme) -> Bool {
        #if canImport(UIKit)
            UIImage(named: name(asset, theme: theme), in: .module, with: nil) != nil
        #else
            Bundle.module.image(forResource: name(asset, theme: theme)) != nil
        #endif
    }

    public var body: some View {
        Image(Self.name(asset, theme: theme), bundle: .module).resizable().scaledToFit().accessibilityHidden(true)
    }
}

/// The theme loader: its lantern, breathing in the theme's glow. Still when Reduce Motion is on.
public struct ThemeLoader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.l10n) private var l10n
    @State private var lit = false

    public init() {}

    public var body: some View {
        VStack(spacing: 14) {
            FanousMotif(.loader)
                .frame(width: 56, height: 56)
                .opacity(lit ? 1 : 0.55)
                .scaleEffect(lit ? 1 : 0.94)
            Text(l10n("common.loading")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !reduceMotion else { lit = true; return }
            withAnimation(.easeInOut(duration: FanousScale.durationGlowPulse / 2).repeatForever(autoreverses: true)) {
                lit = true
            }
        }
    }
}

/// A skeleton block with the web's sweeping shine, which runs in the reading direction.
public struct SkeletonBlock: View {
    @Environment(\.fanous) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1
    private let radius: KeyPath<FanousRadii, Double>

    public init(radius: KeyPath<FanousRadii, Double> = \.md) { self.radius = radius }

    public var body: some View {
        let shape = FanousShape.rounded(theme.radius[keyPath: radius])
        shape.fill(Color(theme.parts.skeletonBg))
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, Color(theme.parts.skeletonShine), .clear], startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: proxy.size.width)
                        .offset(x: phase * proxy.size.width)
                    }
                    .clipShape(shape)
                }
            }
            .onAppear {
                withAnimation(.linear(duration: FanousScale.durationGlowPulse).repeatForever(autoreverses: false)) { phase = 1 }
            }
            .accessibilityHidden(true)
    }
}

/// An empty state: the theme's motif, a title and a line of help.
public struct EmptyStateView: View {
    private let title: String
    private let message: String?

    public init(title: String, message: String? = nil) {
        self.title = title
        self.message = message
    }

    public var body: some View {
        VStack(spacing: 8) {
            FanousMotif(.loader).frame(width: 44, height: 44).opacity(0.8).padding(.bottom, 4)
            Text(title).fanousFont(.title).foregroundStyle(Fanous.part(\.emptyTitle))
            if let message { Text(message).fanousFont(.body).foregroundStyle(Fanous.part(\.emptyBody)) }
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, FanousScale.spacingXxxl)
        .padding(.horizontal, FanousScale.spacingXl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Full-area error with a retry action, on a raised card.
public struct ErrorStateView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    private let textRole: FanousTextRole
    private let buttonTextRole: FanousTextRole
    private let message: String?
    /// Another icon than this one stands for something that did not go wrong.
    public static let errorIcon = "exclamationmark.triangle"
    private let icon: String
    private let retryTitle: String?
    private let retry: () -> Void

    public init(
        textRole: FanousTextRole = .body, buttonTextRole: FanousTextRole = .label, message: String? = nil,
        icon: String = ErrorStateView.errorIcon, retryTitle: String? = nil, retry: @escaping () -> Void
    ) {
        self.message = message
        self.icon = icon
        self.retryTitle = retryTitle
        self.textRole = textRole
        self.buttonTextRole = buttonTextRole
        self.retry = retry
    }

    public var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(icon == Self.errorIcon ? Fanous.errorText : Fanous.textSecondary)
                .accessibilityHidden(true)
            Text(message ?? l10n("common.error.load")).fanousFont(textRole).foregroundStyle(Fanous.textPrimary)
                .multilineTextAlignment(.center)
            Button(retryTitle ?? l10n("common.retry"), action: retry)
                .buttonStyle(FanousButtonStyle(.primary, textRole: buttonTextRole))
                .accessibilityIdentifier("retry")
        }
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 420)
        .fanousMaterial(.raised) { .rounded($0.xl) }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// The page wash behind a whole screen, under the safe areas.
    public func fanousPage() -> some View { modifier(FanousPageBackground()) }

    /// The page wash behind a `List` or `Form`, in place of the system's own black, grey or white. Its rows take
    /// `fanousRows`. On Apple TV a list has no background of its own to hide.
    public func fanousListPage() -> some View {
        #if os(tvOS)
            // Every button, link and switch of the list, so a row added later has a focus that can be read too.
            buttonStyle(TVRowButtonStyle(fullWidth: true)).toggleStyle(TVRowToggleStyle()).fanousPage()
        #else
            scrollContentBackground(.hidden).fanousPage()
        #endif
    }

    /// The rows of a grouped list on the theme's raised surface. The Mac's lists have no cards: their rows lie on the page.
    @ViewBuilder public func fanousRows() -> some View {
        #if os(iOS)
            listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
        #elseif os(tvOS)
            // The row draws its own surface and focus (`TVRowButtonStyle`), out to the edges of the list.
            listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: TVRow.inset, bottom: 0, trailing: TVRow.inset))
        #else
            self
        #endif
    }

    /// A list's row of video cards: on the page itself and as wide as the list, as the cards are on Home. Give it a
    /// section of its own, so the rows around it keep their corners. The section rounds its last row too, so the room
    /// under the cards keeps the last line of text clear of that curve.
    @ViewBuilder public func fanousCardsRow() -> some View {
        #if os(iOS)
            listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: FanousScale.spacingLg, trailing: 0))
        #else
            self
        #endif
    }

    /// The page colour over the bottom safe area (the home indicator, the floating tab bar, iPadOS's window corner),
    /// so scrolled content never sits under them: the last rows scroll up clear of the bar instead. `corner` adds room
    /// for the iPad window's resize corner, and scroll content ends that much higher again, so the last row's text never
    /// meets the corner's arc.
    public func fanousBottomEdge(corner: CGFloat = 0) -> some View {
        contentMargins(.bottom, corner * 2, for: .scrollContent).overlay {
            GeometryReader { geometry in
                FanousSurfaceKind(kind: .page, shape: .rect)
                    .mask(alignment: .bottom) {
                        Rectangle().frame(
                            height: geometry.safeAreaInsets.bottom + (geometry.safeAreaInsets.bottom > 0 ? corner : 0))
                    }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct FanousPageBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background { FanousSurfaceKind(kind: .page, shape: .rect).ignoresSafeArea() }
    }
}

/// A card in the theme's `card` material (frosted, gold edge and glow in Fawanees), with an optional footer.
/// Owner rule: a card's buttons live in its footer, at the trailing end; status or a note sits at the leading end.
public struct FanousCard<Content: View, Status: View, Actions: View>: View {
    @Environment(\.fanous) private var theme
    private let content: Content
    private let status: Status
    private let actions: Actions
    private let hasFooter: Bool

    /// A card with a footer: `status` at the leading end, `actions` at the trailing end.
    public init(
        @ViewBuilder content: () -> Content, @ViewBuilder status: () -> Status, @ViewBuilder actions: () -> Actions
    ) {
        self.content = content()
        self.status = status()
        self.actions = actions()
        hasFooter = true
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hasFooter {
                Rectangle().fill(Color(theme.colors.divider)).frame(height: 1).accessibilityHidden(true)
                HStack(spacing: FanousScale.spacingSm) {
                    status
                    Spacer(minLength: FanousScale.spacingSm)
                    actions
                }
                .padding(.horizontal, FanousScale.spacingMd)
                .padding(.vertical, FanousScale.spacingSm)
            }
        }
        .fanousMaterial(.card) { .rounded($0.xl) }
    }
}

extension FanousCard where Status == EmptyView, Actions == EmptyView {
    /// A card without a footer.
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
        status = EmptyView()
        actions = EmptyView()
        hasFooter = false
    }
}

extension FanousCard where Status == EmptyView {
    /// A card whose footer holds only actions, at the trailing end.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.content = content()
        status = EmptyView()
        self.actions = actions()
        hasFooter = true
    }
}

/// A text field's placeholder in the theme's placeholder colour (`formPlaceholder`, at least 4.5:1 on the raised field
/// surface in every theme and mode). The system's placeholder grey is about 1.7:1 on a light field (Apple #107).
@MainActor public func fanousPrompt(_ text: String) -> Text {
    Text(text).foregroundStyle(Fanous.part(\.formPlaceholder))
}

extension View {
    /// A text field's placeholder and text start where the line starts: at the right in Arabic. A latin value (a title
    /// pattern like {{filename}}) stays readable: the line starts at the right, its characters keep their own order.
    public func fanousFieldAlignment() -> some View { modifier(FieldAlignment()) }

    /// `fanousFieldAlignment` for a row of a Form whose label is the field's own title. The Mac's Form draws that title
    /// beside the field, as part of it: turning the field put the title at the wrong side in Arabic. There the Form
    /// aligns the text itself.
    @ViewBuilder public func fanousFormFieldAlignment() -> some View {
        #if os(macOS)
            self
        #else
            fanousFieldAlignment()
        #endif
    }

    /// A text field for handles and email addresses, found by its accessibility identifier. In Arabic, iOS reads what is
    /// being typed right to left, so "@huda" showed as "huda@" until the field lost the focus.
    public func fanousHandleField(_ identifier: String) -> some View {
        accessibilityIdentifier(identifier)
            #if os(iOS)
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) {
                    HandleField.readLeftToRight($0.object, identifier: identifier)
                }
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) {
                    HandleField.readLeftToRight($0.object, identifier: identifier)
                }
            #endif
    }
}

#if os(iOS)
    @MainActor enum HandleField {
        /// SwiftUI has no setting for this: neither the layout direction nor `writingDirection` reaches the typed text.
        static func readLeftToRight(_ object: Any?, identifier: String) {
            guard let field = object as? UITextField, field.accessibilityIdentifier == identifier else { return }
            field.semanticContentAttribute = .forceLeftToRight
            // The Arabic keyboard marks what it types right to left, whatever the field's own direction.
            if let text = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) {
                field.setBaseWritingDirection(.leftToRight, for: text)
            }
        }
    }
#endif

private struct FieldAlignment: ViewModifier {
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        // The UIKit field behind a TextField is already mirrored by the app's forced direction (UIKitLayoutDirection),
        // and a leading alignment then lands on the left. Laid out left to right and aligned to the trailing edge it is
        // at the right. The locale decides, not the environment's layout direction, which a sheet may not carry.
        if locale.language.languageCode == .arabic {
            content.multilineTextAlignment(.trailing).environment(\.layoutDirection, .leftToRight)
        } else {
            content
        }
    }
}
