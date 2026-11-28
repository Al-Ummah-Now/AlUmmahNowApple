#if os(iOS)
    import SwiftUI

    /// A system popover whose rows follow the app's language even when the system language differs.
    public struct SettingsPopover<Content: View>: View {
        @Environment(\.l10n) private var l10n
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
        private let title: String
        private let symbol: String?

        public init(_ title: String, symbol: String? = nil) {
            self.title = title
            self.symbol = symbol
        }

        public var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                Text(title).fanousFont(.body).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let symbol {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
#endif
