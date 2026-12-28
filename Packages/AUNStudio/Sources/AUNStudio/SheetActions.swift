import AUNDesign
import SwiftUI

extension View {
    /// Cancel and the one action of a sheet: in the bar at the top on iPhone and iPad, at the bottom on the Mac. The Mac's
    /// own toolbar draws an action that cannot be used yet white on white in light mode.
    func sheetActions(cancelIdentifier: String, @ViewBuilder action: () -> some View) -> some View {
        modifier(SheetActions(cancelIdentifier: cancelIdentifier, action: action()))
    }
}

private struct SheetActions<Action: View>: ViewModifier {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let cancelIdentifier: String
    let action: Action

    private var cancel: some View {
        Button(l10n("common.cancel")) { dismiss() }.accessibilityIdentifier(cancelIdentifier)
    }

    func body(content: Content) -> some View {
        #if os(macOS)
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Spacer()
                    cancel.keyboardShortcut(.cancelAction)
                    action.keyboardShortcut(.defaultAction)
                }
                .padding().fanousMaterial(.card)
                // The card's edge lets through what is behind it: the form's text.
                .background(Fanous.background)
            }
        #else
            content.toolbar {
                ToolbarItem(placement: .cancellationAction) { cancel }
                ToolbarItem(placement: .confirmationAction) { action }
            }
        #endif
    }
}
