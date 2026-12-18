import SwiftUI

extension View {
    /// A sheet's Close. iOS shows it in the navigation bar. A Mac sheet with a navigation stack draws no
    /// cancellation-action toolbar item, which left Esc as the only way out, so on the Mac it sits in a bar along the
    /// sheet's bottom edge, at the trailing end as Mac sheets place their buttons. Put it on the stack's root screen.
    /// `inWindow` is for a screen pushed in a window's own navigation rather than shown in a sheet: on the Mac its Close
    /// sits in the window toolbar beside the back button, as the header's controls do, instead of a bottom bar.
    public func sheetCloseButton(
        _ title: String, id: String, inWindow: Bool = false, close: @escaping () -> Void
    ) -> some View {
        modifier(SheetCloseButton(title: title, id: id, inWindow: inWindow, close: close))
    }
}

private struct SheetCloseButton: ViewModifier {
    let title: String
    let id: String
    let inWindow: Bool
    let close: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
            if inWindow {
                content.toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button(title, action: close)
                            .buttonStyle(FanousHeaderButtonStyle(.pill))
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier(id)
                    }
                }
            } else {
                sheetBar(content)
            }
        #elseif os(tvOS)
            // On the page, not in the navigation bar: the bar draws its own button there whatever the style, white text
            // on a pale pill in light mode. The theme's secondary button reads in both modes and draws its focus ring.
            content.safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Button(title, action: close)
                        .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                        .accessibilityIdentifier(id)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
            }
        #else
            content.toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(title, action: close).accessibilityIdentifier(id)
                }
            }
        #endif
    }

    #if os(macOS)
        private func sheetBar(_ content: Content) -> some View {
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
        }
    #endif
}
