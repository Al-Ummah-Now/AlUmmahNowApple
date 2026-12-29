#if os(iOS)
    import SwiftUI

    /// A system popover whose rows follow the app's language even when the system language differs. Escape on a hardware
    /// keyboard closes it, as it closes a menu.
    public struct SettingsPopover<Content: View>: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        private let content: Content

        public init(@ViewBuilder content: () -> Content) {
            self.content = content()
        }

        public var body: some View {
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(idealWidth: 310, maxWidth: 310, maxHeight: 640)
            .foregroundStyle(Fanous.textPrimary)
            .background(SettingsPopoverEscapeKey { dismiss() }.accessibilityHidden(true))
            .accessibilityAction(.escape) { dismiss() }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            .presentationCompactAdaptation(.popover)
        }

        private var rows: some View {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
        }
    }

    /// A full-width row with the label at the leading edge and any accessory at the trailing edge.
    public struct SettingsPopoverRow: View {
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        private let title: String
        private let detail: String?
        private let symbol: String?

        public init(_ title: String, detail: String? = nil, symbol: String? = nil) {
            self.title = title
            self.detail = detail
            self.symbol = symbol
        }

        public var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                // One under the other where large text leaves no room beside it.
                if let detail, dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 0) {
                        name
                        chosen(detail)
                    }
                    Spacer(minLength: 0)
                } else {
                    name
                    Spacer(minLength: 0)
                    if let detail { chosen(detail) }
                }
                if let symbol {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }

        private var name: some View { Text(title).fanousFont(.body).multilineTextAlignment(.leading) }

        private func chosen(_ detail: String) -> some View {
            Text(detail).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
        }
    }

    /// Hears Escape while the popover is open: it takes the keyboard's focus, as nothing else in the popover does.
    struct SettingsPopoverEscapeKey: UIViewRepresentable {
        let action: () -> Void

        func makeUIView(context: Context) -> Listener { Listener(action: action) }

        func updateUIView(_ view: Listener, context: Context) { view.action = action }

        final class Listener: UIView {
            var action: () -> Void

            init(action: @escaping () -> Void) {
                self.action = action
                super.init(frame: .zero)
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            override var canBecomeFirstResponder: Bool { true }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil { becomeFirstResponder() }
            }

            override var keyCommands: [UIKeyCommand]? {
                let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))
                escape.wantsPriorityOverSystemBehavior = true
                return [escape]
            }

            @objc private func close() { action() }
        }
    }
#endif
