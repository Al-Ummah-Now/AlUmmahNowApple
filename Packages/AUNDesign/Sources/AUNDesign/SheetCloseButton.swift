import SwiftUI

extension View {
    /// A sheet's Close. iOS shows it in the navigation bar. A Mac sheet with a navigation stack draws no
    /// cancellation-action toolbar item, which left Esc as the only way out, so on the Mac it sits in a bar along the
    /// sheet's bottom edge, at the trailing end as Mac sheets place their buttons. Put it on the stack's root screen.
    public func sheetCloseButton(_ title: String, id: String, close: @escaping () -> Void) -> some View {
        modifier(SheetCloseButton(title: title, id: id, close: close))
    }
}

private struct SheetCloseButton: ViewModifier {
    let title: String
    let id: String
    let close: () -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    Button(title, action: close)
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier(id)
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
                .background(Fanous.surfaceRaised)
            }
        #else
            content.toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(title, action: close).accessibilityIdentifier(id)
                }
            }
        #endif
    }
}
