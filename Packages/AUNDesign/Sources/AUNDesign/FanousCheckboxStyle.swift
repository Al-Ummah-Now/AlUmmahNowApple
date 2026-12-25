#if os(macOS)
    import SwiftUI

    /// A checkbox with an outline that is seen on a card in both modes, on the line of its text. The system's own is a
    /// faint fill without an outline while it is off, and it stands above the first line.
    public struct FanousCheckboxStyle: ToggleStyle {
        @Environment(\.isEnabled) private var isEnabled
        @ScaledMetric(relativeTo: .body) private var size: CGFloat = 16

        public init() {}

        public func makeBody(configuration: Configuration) -> some View {
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                    Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                        // Not `fanousFont`: it moves letters inside their line, and a symbol would stay behind.
                        .font(.system(size: size))
                        .foregroundStyle(configuration.isOn ? Fanous.accent : Fanous.textSecondary)
                    configuration.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.6)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
            }
        }
    }
#endif
