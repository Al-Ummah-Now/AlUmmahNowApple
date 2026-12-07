import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A count tile: the number large, the status under it, in the card material.
struct KPITile: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var countSize: CGFloat = 26
    let label: String
    let value: Int
    var alert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(DisplayFormat.number(value, l10n.language))
                .font(.system(size: countSize, weight: .bold)).monospacedDigit()
                .foregroundStyle(alert && value > 0 ? Fanous.errorText : Fanous.textPrimary)
            Text(label).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
        }
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityElement(children: .combine)
    }
}
