import AUNCoreBridge
import AUNDesign
import SwiftUI

enum TagChipSize {
    static let height: CGFloat = 36
}

/// A tag's text on one line, in its own direction. Text that does not fit ends in "…".
private struct TagText: View {
    let tag: String

    var body: some View {
        Text(verbatim: tag).fanousFont(.label).lineLimit(1).truncationMode(.tail)
            .environment(\.layoutDirection, TagRules.isRightToLeft(tag) ? .rightToLeft : .leftToRight)
    }
}

/// The whole tag: a tooltip where there is a pointer, and after a long press where there is not.
private struct WholeTag: ViewModifier {
    @Environment(\.l10n) private var l10n
    let tag: String
    let detail: String?
    @Binding var isShown: Bool

    func body(content: Content) -> some View {
        content
            .help(detail.map { "\(tag)\n\($0)" } ?? tag)
            #if os(iOS)
                .popover(isPresented: $isShown) {
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        Text(verbatim: tag).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        if let detail { Text(detail).fanousFont(.caption).foregroundStyle(Fanous.textSecondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 280, alignment: .leading)
                    .padding(FanousScale.spacingLg)
                    .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                    .presentationCompactAdaptation(.popover)
                    .accessibilityIdentifier("tag-whole")
                }
            #endif
    }
}

/// A tap does what the button does; a long press shows the whole tag instead.
private struct TapOrHoldStyle: PrimitiveButtonStyle {
    let hold: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        #if os(iOS)
            configuration.label
                .onTapGesture { configuration.trigger() }
                .onLongPressGesture(perform: hold)
                .accessibilityAddTraits(.isButton)
        #else
            Button(configuration).buttonStyle(.plain)
        #endif
    }
}

private struct ChipCross: View {
    let label: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Fanous.textSecondary)
                // Both grow with the text size, so the cross stays clear of the text and the edge.
                .padding(.horizontal, 10)
                .frame(minWidth: 32, minHeight: TagChipSize.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// A tag on the item, with its remove button.
struct TagChip: View {
    @Environment(\.l10n) private var l10n
    let tag: String
    let identifier: String
    let remove: () -> Void
    @State private var showsWhole = false

    var body: some View {
        HStack(spacing: 0) {
            TagText(tag: tag).foregroundStyle(Fanous.textPrimary)
                .padding(.leading, 12)
                .frame(minHeight: TagChipSize.height)
                .contentShape(Rectangle())
                #if os(iOS)
                    .onLongPressGesture { showsWhole = true }
                #endif
                .accessibilityLabel(tag)
                .accessibilityIdentifier("\(identifier)-chip")
            ChipCross(label: l10n("studio.tags.remove", tag), identifier: "\(identifier)-remove", action: remove)
        }
        .background(Capsule().fill(Fanous.primary.opacity(0.14)))
        .overlay(Capsule().strokeBorder(Fanous.outline, lineWidth: 1))
        .modifier(WholeTag(tag: tag, detail: nil, isShown: $showsWhole))
        .accessibilityElement(children: .contain)
    }
}

/// A tag that one tap adds, and its × takes away for as long as the form is open.
struct TagSuggestionChip: View {
    @Environment(\.l10n) private var l10n
    let suggestion: TagSuggestion
    let showsLanguage: Bool
    let identifier: String
    let add: () -> Void
    let dismiss: () -> Void
    @State private var showsWhole = false

    private var detail: String? {
        showsLanguage ? TagFieldText.language(suggestion, l10n) : TagFieldText.origin(suggestion, l10n)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: add) {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.caption.weight(.semibold)).foregroundStyle(Fanous.accent)
                    TagText(tag: suggestion.tag).foregroundStyle(Fanous.textPrimary)
                    if showsLanguage {
                        Text(verbatim: "· \(TagFieldText.language(suggestion, l10n))")
                            .fanousFont(.label).foregroundStyle(Fanous.textSecondary).lineLimit(1).fixedSize()
                    }
                }
                .padding(.leading, 12)
                .frame(minHeight: TagChipSize.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(TapOrHoldStyle { showsWhole = true })
            .accessibilityLabel(l10n("studio.tags.add", suggestion.tag))
            .accessibilityValue(detail ?? "")
            .accessibilityIdentifier(identifier)
            ChipCross(
                label: l10n("studio.tags.dismiss", suggestion.tag), identifier: "\(identifier)-dismiss", action: dismiss)
        }
        .overlay(Capsule().strokeBorder(Fanous.outline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .modifier(WholeTag(tag: suggestion.tag, detail: detail, isShown: $showsWhole))
        .accessibilityElement(children: .contain)
    }
}
