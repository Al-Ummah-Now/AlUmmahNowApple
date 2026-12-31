#if !os(tvOS)
    import SwiftUI

    /// Whether something in a sheet was written and is not saved or sent.
    private struct DraftKey: PreferenceKey {
        static let defaultValue = false
        static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
    }

    extension View {
        /// "Discard changes?" before a sheet or a form is left with something written in it. An alert, not a confirmation
        /// dialog: where a dialog points at its button, the system leaves its "Keep editing" out.
        public func discardQuestion(isAsked: Binding<Bool>, discard: @escaping () -> Void) -> some View {
            modifier(DiscardQuestion(isAsked: isAsked, discard: discard))
        }

        /// Says to the sheet around it that this part holds something written, as long as `isWritten`.
        public func holdsDraft(_ isWritten: Bool) -> some View { preference(key: DraftKey.self, value: isWritten) }

        /// Hears it from the parts inside.
        public func hearsDraft(_ hasDraft: Binding<Bool>) -> some View {
            onPreferenceChange(DraftKey.self) { hasDraft.wrappedValue = $0 }
        }
    }

    private struct DiscardQuestion: ViewModifier {
        @Environment(\.l10n) private var l10n
        @Binding var isAsked: Bool
        let discard: () -> Void

        func body(content: Content) -> some View {
            content.alert(l10n("common.discard.title"), isPresented: $isAsked) {
                Button(l10n("common.discard.keep"), role: .cancel) {}
                Button(l10n("common.discard"), role: .destructive, action: discard)
            } message: {
                Text(l10n("common.discard.body"))
            }
        }
    }
#endif
