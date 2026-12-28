import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A destructive action explained in the app, with Cancel focused (for keyboard, Full Keyboard Access and VoiceOver).
/// Shared with the Admin app (ban, remove, suspend, sign out).
public struct ConfirmSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @FocusState private var cancelFocused: Bool
    @AccessibilityFocusState private var cancelSpoken: Bool
    @State private var contentHeight: CGFloat = 240

    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    public init(
        title: String, message: String, actionTitle: String, action: @escaping () -> Void
    ) {
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: FanousScale.spacingLg) {
                Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(Fanous.errorText)
                    .accessibilityHidden(true)
                Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                // Never truncated: the explanation is the point of the sheet.
                Text(message).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits {
                    HStack(spacing: FanousScale.spacingMd) { buttons }
                    VStack(spacing: FanousScale.spacingMd) { buttons }
                }
            }
            .multilineTextAlignment(.center)
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            #if os(iOS)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { height in
                    if height > 0 { contentHeight = ceil(height) }
                }
            #endif
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
            cancelFocused = true
            cancelSpoken = true
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(iOS)
            // As tall as its words: half a screen left an iPad's box mostly empty (Apple #264).
            .presentationDetents([.height(contentHeight)])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #endif
    }

    @ViewBuilder private var buttons: some View {
        Button(l10n("common.cancel")) { dismiss() }
            .buttonStyle(FanousButtonStyle(.primary))
            .cancelShortcut()
            .focused($cancelFocused)
            .accessibilityFocused($cancelSpoken)
            .accessibilityIdentifier("confirm-cancel")
        Button(role: .destructive) {
            dismiss()
            action()
        } label: {
            Text(actionTitle).foregroundStyle(Fanous.errorText)
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .accessibilityIdentifier("confirm-action")
    }
}

/// A round avatar with the first letter as a fallback.
public struct AvatarView: View {
    let name: String
    let url: URL?
    var size: Double = 36
    /// The hairline ring; the header avatar has none, as on the web (owner, 2026-11-13).
    var ring = true
    let inHeader: Bool

    public init(name: String, url: URL?, size: Double = 36, ring: Bool = true, inHeader: Bool = false) {
        self.name = name
        self.url = url
        self.size = size
        self.ring = ring
        self.inHeader = inHeader
    }

    public var body: some View {
        let background = inHeader ? AnyShapeStyle(Fanous.part(\.navSearchBg)) : AnyShapeStyle(Fanous.initialFill)
        let foreground = inHeader ? AnyShapeStyle(Fanous.part(\.navText)) : AnyShapeStyle(Fanous.initialText)
        ZStack {
            Circle().fill(background)
            letter.foregroundStyle(foreground).dynamicTypeSize(...DynamicTypeSize.large)
            if let url {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() }
                }
                .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .overlay { if ring { Circle().strokeBorder(Fanous.outline, lineWidth: 1) } }
        .accessibilityHidden(true)
    }

    /// A large picture has a letter of its size.
    @ViewBuilder private var letter: some View {
        let text = Text(Self.initial(of: name))
        if size > 56 { text.font(.system(size: size * 0.4, weight: .semibold)) } else { text.fanousFont(.label) }
    }

    /// The first letter of the first word; an Arabic «ال» article is skipped when the word is longer than it
    /// («الأمة الآن» → «أ», not «ا»). Latin names keep their first letter, upper-cased.
    nonisolated public static func initial(of name: String) -> String {
        let word = name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        let stem = word.hasPrefix("ال") && word.count > 2 ? String(word.dropFirst(2)) : word
        return String(stem.prefix(1)).uppercased()
    }
}

extension View {
    /// Escape cancels, where there is a keyboard (not on Apple TV).
    @ViewBuilder func cancelShortcut() -> some View {
        #if os(tvOS)
            self
        #else
            keyboardShortcut(.cancelAction)
        #endif
    }
}
