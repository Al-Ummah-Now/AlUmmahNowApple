import SwiftUI

extension View {
    /// The box of a form field that lies on a card or a page, with a plain text field or a menu in it.
    public func fanousFieldBox() -> some View { modifier(FanousFieldBox()) }
}

private struct FanousFieldBox: ViewModifier {
    @Environment(\.fanous) private var theme

    func body(content: Content) -> some View {
        let shape = FanousShape.rounded(theme.radius.lg)
        content
            .padding(.horizontal, FanousScale.spacingMd)
            .padding(.vertical, FanousScale.spacingSm)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(Fanous.part(\.formInputBg), in: shape)
            .overlay { shape.strokeBorder(Fanous.part(\.formInputBorder), lineWidth: 1) }
            .contentShape(shape)
    }
}
