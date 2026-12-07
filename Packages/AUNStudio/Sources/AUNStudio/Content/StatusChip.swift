import AUNDesign
import SwiftUI

/// A status filter chip: the selected one in the gold primary material, the others outlined.
struct StatusChip: View {
    @Environment(\.fanous) private var theme
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .fanousFont(.label)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? Color(theme.parts.buttonPrimaryText) : Color(theme.colors.textSecondary))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background {
                    if selected {
                        FanousSurfaceKind(kind: .primary, shape: .capsule)
                    } else {
                        Capsule().strokeBorder(Color(theme.colors.outline), lineWidth: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
