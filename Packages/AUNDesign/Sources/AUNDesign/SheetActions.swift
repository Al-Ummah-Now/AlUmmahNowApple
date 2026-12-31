#if !os(tvOS)
    import SwiftUI

    extension View {
        /// Cancel and the one action of a sheet, in a bar at the bottom: the last thing on the page and always on the
        /// screen, above the keyboard and the home indicator. A sheet's own toolbar put them at the top on iPhone and iPad,
        /// with the whole page below Save, and draws an action that cannot be used yet white on white on the Mac in light
        /// mode. While the sheet `hasDraft`, a tap beside it or a swipe does not close it, and Cancel asks first. While what
        /// was written `isSending`, Cancel closes at once: nothing is thrown away.
        public func sheetActions(
            cancelIdentifier: String, hasDraft: Bool = false, isSending: Bool = false, @ViewBuilder action: () -> some View
        ) -> some View {
            modifier(
                DraftSheetActions(
                    identifier: cancelIdentifier, hasDraft: hasDraft, isSending: isSending, action: action()))
        }

        /// The same bar for a page that is left in its own way. Return does not press the action where `returnActs` is false.
        public func sheetActions(
            cancel: some View, returnActs: Bool = true, @ViewBuilder action: () -> some View
        ) -> some View {
            modifier(SheetActions(cancel: cancel, returnActs: returnActs, action: action()))
        }
    }

    private struct DraftSheetActions<Action: View>: ViewModifier {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var asksToDiscard = false
        let identifier: String
        let hasDraft: Bool
        let isSending: Bool
        let action: Action

        func body(content: Content) -> some View {
            content
                .modifier(SheetActions(cancel: cancel, returnActs: true, action: action))
                .interactiveDismissDisabled(hasDraft || isSending)
                .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
        }

        private var cancel: some View {
            Button(l10n("common.cancel")) {
                if hasDraft && !isSending { asksToDiscard = true } else { dismiss() }
            }
            .accessibilityIdentifier(identifier)
        }
    }

    private struct SheetActions<Cancel: View, Action: View>: ViewModifier {
        let cancel: Cancel
        let returnActs: Bool
        let action: Action

        func body(content: Content) -> some View {
            content.safeAreaInset(edge: .bottom, spacing: 0) { bar }
        }

        #if os(macOS)
            private var bar: some View {
                MacSheetButtons {
                    Spacer(minLength: 0)
                    cancel.buttonStyle(FanousButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                    action.buttonStyle(MacSheetActionStyle()).keyboardShortcut(returnActs ? .defaultAction : nil)
                }
            }
        #else
            private var bar: some View {
                // One above the other where large text leaves no room side by side.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FanousScale.spacingMd) { buttons }
                    VStack(spacing: FanousScale.spacingSm) { buttons }
                }
                // As the system's own bars: the largest sizes would leave no room for the form above an open keyboard.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
                // Down to the edge, also behind the keyboard: its round corners showed a strip of the form.
                .background { Rectangle().fill(Fanous.background).ignoresSafeArea(.all, edges: .bottom) }
                .overlay(alignment: .top) { Rectangle().fill(Fanous.divider).frame(height: 1) }
            }

            @ViewBuilder private var buttons: some View {
                cancel.buttonStyle(WideButtonStyle(kind: .secondary))
                action.buttonStyle(WideButtonStyle(kind: .primary))
            }
        #endif
    }

    #if os(iOS)
        /// The bar's buttons share its width.
        private struct WideButtonStyle: PrimitiveButtonStyle {
            let kind: FanousButtonStyle.Kind

            func makeBody(configuration: Configuration) -> some View {
                Button(role: configuration.role) {
                    configuration.trigger()
                } label: {
                    configuration.label.lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(kind))
            }
        }
    #endif
#endif
