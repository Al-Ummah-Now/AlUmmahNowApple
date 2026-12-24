import AUNDesign
import SwiftUI

/// A count tile: the number large (compact from 1,000, as every stat tile), the status under it, in the card material.
/// A button to the videos it counts, with the chevron every opening row has.
struct KPITile: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var countSize: CGFloat = 26
    let label: String
    let value: Int
    var alert = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: FanousScale.spacingXs) {
                    Text(count)
                        .font(.system(size: countSize, weight: .bold)).monospacedDigit()
                        .foregroundStyle(alert && value > 0 ? Fanous.errorText : Fanous.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    OpensChevron()
                }
                // No minimum scale: with the exact line height (iOS 26) a shrinkable one-line label was cut mid-word.
                Text(label).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
            }
            .padding(FanousScale.spacingMd)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(OpensButtonStyle(material: .card))
        .accessibilityLabel(label)
        .accessibilityValue(count)
    }

    private var count: String { DisplayFormat.count(value, l10n.language) }
}

/// Says that a tile or a row opens something. It points the reading direction's way by itself.
struct OpensChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(Fanous.textSecondary)
            .accessibilityHidden(true)
    }
}

/// A tile or a row that opens something: its own material (none for a row on a card), under the hover material while
/// pressed or pointed at.
struct OpensButtonStyle: ButtonStyle {
    let material: FanousMaterialKind?

    func makeBody(configuration: Configuration) -> some View { Surface(material: material, configuration: configuration) }

    private struct Surface: View {
        @Environment(\.fanous) private var theme
        @State private var hovering = false
        let material: FanousMaterialKind?
        let configuration: ButtonStyleConfiguration

        var body: some View {
            let shape = FanousShape.rounded(theme.radius.lg)
            configuration.label
                .background { if configuration.isPressed || hovering { FanousSurfaceKind(kind: .hover, shape: shape) } }
                .background { if let material { FanousSurfaceKind(kind: material, shape: shape) } }
                // The outline VoiceOver draws is the tile's, without its shadow.
                .contentShape([.interaction, .accessibility], shape)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: FanousScale.durationFast), value: configuration.isPressed)
        }
    }
}
