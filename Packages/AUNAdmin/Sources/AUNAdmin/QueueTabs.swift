import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The lists in one row. Where the four do not fit, those that need nobody are behind "More"; where not even two fit, in
/// the largest text, one button names the chosen list and opens all of them.
struct QueueTabs: View {
    @Environment(\.l10n) private var l10n
    @Binding var tab: ReviewTab

    var body: some View {
        Group {
            #if os(macOS)
                // One layout: in a ViewThatFits the app stood still for good when another list was chosen.
                withMore
            #else
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FanousScale.spacingSm) { chips(ReviewTab.main + ReviewTab.more) }.fixedSize()
                    withMore.fixedSize()
                    menu(ReviewTab.main + ReviewTab.more, title: l10n(tab.titleKey), isChosen: true)
                }
            #endif
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n("admin.queue.tabs"))
        .accessibilityIdentifier("queue-tabs")
    }

    private var withMore: some View {
        HStack(spacing: QueueChip.gap) {
            chips(ReviewTab.main)
            menu(ReviewTab.more, title: l10n("admin.more"), isChosen: ReviewTab.more.contains(tab))
        }
    }

    private func chips(_ tabs: [ReviewTab]) -> some View {
        ForEach(tabs, id: \.self) { option in
            Button {
                tab = option
            } label: {
                QueueChip(title: l10n(option.titleKey), isChosen: tab == option)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(tab == option ? .isSelected : [])
            .accessibilityIdentifier("queue-tab-\(option.rawValue)")
        }
    }

    private func menu(_ tabs: [ReviewTab], title: String, isChosen: Bool) -> some View {
        Menu {
            ForEach(tabs, id: \.self) { option in
                Button {
                    tab = option
                } label: {
                    if tab == option {
                        Label(l10n(option.titleKey), systemImage: "checkmark")
                    } else {
                        Text(l10n(option.titleKey))
                    }
                }
                .accessibilityAddTraits(tab == option ? .isSelected : [])
                .accessibilityIdentifier("queue-list-\(option.rawValue)")
            }
        } label: {
            QueueChip(title: title, isChosen: isChosen, opensMenu: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityValue(isChosen ? l10n(tab.titleKey) : "")
        .accessibilityIdentifier("queue-more-lists")
    }
}

/// One list's name: raised from the page, and in the theme's gold when it is the one shown.
private struct QueueChip: View {
    /// The Mac's column is as narrow as its longest Arabic names allow: there the names stand closer.
    #if os(macOS)
        static let gap: CGFloat = 6
        private static let side: CGFloat = 10
    #else
        static let gap = FanousScale.spacingSm
        private static let side: CGFloat = 14
    #endif

    let title: String
    let isChosen: Bool
    var opensMenu = false

    var body: some View {
        HStack(spacing: 4) {
            // As wide as when it is chosen: the names beside it moved with every choice.
            // On one line, and never wider than its button.
            Text(title).fontWeight(.semibold).lineLimit(1).hidden()
                .overlay {
                    Text(title).fontWeight(isChosen ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.75)
                }
            if opensMenu {
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            }
        }
        .fanousFont(.label)
        .foregroundStyle(isChosen ? AnyShapeStyle(Fanous.part(\.drawerActiveText)) : AnyShapeStyle(Fanous.textPrimary))
        .padding(.horizontal, Self.side).frame(minHeight: 38)
        .background { FanousSurfaceKind(kind: isChosen ? .active : .card, shape: .rounded(19)) }
        .contentShape(Capsule())
    }
}

extension View {
    /// A row of the queue as a card on the page; the open one has the theme's own ring instead of the system's highlight.
    func queueCard(isPicked: Bool) -> some View { modifier(QueueCard(isPicked: isPicked)) }
}

private struct QueueCard: ViewModifier {
    @Environment(\.fanous) private var theme
    let isPicked: Bool

    func body(content: Content) -> some View {
        content
            .multilineTextAlignment(.leading)
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .overlay {
                if isPicked { RoundedRectangle(cornerRadius: theme.radius.lg).strokeBorder(Fanous.primary, lineWidth: 2) }
            }
            .contentShape(Rectangle())
            .background { QueueWithoutHighlight() }
    }
}

#if os(macOS)
    /// The table keeps its selection and arrow keys and draws no highlight of its own behind the cards.
    private struct QueueWithoutHighlight: NSViewRepresentable {
        func makeNSView(context: Context) -> Finder { Finder() }

        func updateNSView(_ view: Finder, context: Context) { view.apply() }

        final class Finder: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                apply()
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            func apply() {
                var above = superview
                while let view = above, !(view is NSTableView) { above = view.superview }
                if let table = above as? NSTableView, table.selectionHighlightStyle != .none {
                    table.selectionHighlightStyle = .none
                }
            }
        }
    }
#else
    /// The open card has its own ring; the system drew a second, square one around the whole row when the list has the
    /// keyboard. The choice follows the arrow keys, so the card's ring shows where they are.
    private struct QueueWithoutHighlight: UIViewRepresentable {
        func makeUIView(context: Context) -> Finder {
            let view = Finder()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: Finder, context: Context) { view.apply() }

        final class Finder: UIView {
            override func didMoveToWindow() {
                super.didMoveToWindow()
                apply()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                apply()
            }

            func apply() {
                var above = superview
                while let view = above, !(view is UICollectionViewCell) { above = view.superview }
                (above as? UICollectionViewCell)?.focusEffect = nil
            }
        }
    }
#endif
