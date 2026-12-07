import AUNDesign
import SwiftUI

/// A count tile: the number large (compact from 1,000, as every stat tile), the status under it, in the card material.
struct KPITile: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var countSize: CGFloat = 26
    let label: String
    let value: Int
    var alert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(DisplayFormat.count(value, l10n.language))
                .font(.system(size: countSize, weight: .bold)).monospacedDigit()
                .foregroundStyle(alert && value > 0 ? Fanous.errorText : Fanous.textPrimary)
            // No minimum scale: with the exact line height (iOS 26) a shrinkable one-line label was cut mid-word.
            Text(label).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
        }
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Combined inside the card: outside it, the element's frame took in the card's shadow and VoiceOver's
        // outline (and the review edge check) ran far past the card.
        .accessibilityElement(children: .combine)
        .fanousMaterial(.card) { .rounded($0.lg) }
    }
}
