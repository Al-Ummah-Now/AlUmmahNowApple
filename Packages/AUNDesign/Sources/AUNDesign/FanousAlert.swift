import SwiftUI

extension View {
    /// The system's alert. On Apple TV a dialog of our own: the system's draws its focused button as a white pill with
    /// the theme's light tint on it, which could not be read, and takes no other style.
    public func fanousAlert(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> some View,
        @ViewBuilder message: @escaping () -> some View = { EmptyView() }
    ) -> some View {
        #if os(tvOS)
            fullScreenCover(isPresented: isPresented) {
                TVDialog(title: title, isPresented: isPresented, actions: actions, message: message)
            }
        #else
            alert(title, isPresented: isPresented, actions: actions, message: message)
        #endif
    }

    /// The same for a value that is asked about.
    public func fanousAlert<Value>(
        _ title: String, isPresented: Binding<Bool>, presenting value: Value?,
        @ViewBuilder actions: @escaping (Value) -> some View, @ViewBuilder message: @escaping (Value) -> some View
    ) -> some View {
        #if os(tvOS)
            fullScreenCover(isPresented: isPresented) {
                TVDialogValue(value: value) { value in
                    TVDialog(
                        title: title, isPresented: isPresented, actions: { actions(value) }, message: { message(value) })
                }
            }
        #else
            alert(title, isPresented: isPresented, presenting: value, actions: actions, message: message)
        #endif
    }
}

#if os(tvOS)
    /// Keeps the value while the dialog fades out, when its owner has let go of it.
    private struct TVDialogValue<Value, Content: View>: View {
        @State private var value: Value?
        private let content: (Value) -> Content

        init(value: Value?, @ViewBuilder content: @escaping (Value) -> Content) {
            _value = State(initialValue: value)
            self.content = content
        }

        var body: some View {
            if let value { content(value) }
        }
    }

    private struct TVDialog<Actions: View, Message: View>: View {
        @Environment(\.l10n) private var l10n
        let title: String
        @Binding var isPresented: Bool
        @ViewBuilder let actions: () -> Actions
        @ViewBuilder let message: () -> Message

        var body: some View {
            ZStack {
                Rectangle().fill(Fanous.background).opacity(0.75).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 32) {
                    Text(title)
                        .font(.title3.weight(.bold)).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("tv-dialog-title")
                    message().font(.body).foregroundStyle(Fanous.textSecondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 40) { actions() }
                        VStack(alignment: .leading, spacing: 32) { actions() }
                    }
                    .buttonStyle(TVDialogButtonStyle(isPresented: $isPresented))
                }
                .multilineTextAlignment(.leading)
                .padding(56)
                .frame(minWidth: 700, maxWidth: 1100, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .fanousMaterial(.card) { .rounded($0.lg) }
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            .presentationBackground(.clear)
            .onExitCommand { isPresented = false }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    /// Closes the dialog and then does what the button says, as the system's alert does. Cancel has the focus first.
    private struct TVDialogButtonStyle: PrimitiveButtonStyle {
        @Binding var isPresented: Bool

        func makeBody(configuration: Configuration) -> some View {
            Choice(isPresented: $isPresented, configuration: configuration)
        }

        private struct Choice: View {
            @FocusState private var focused: Bool
            @Binding var isPresented: Bool
            let configuration: PrimitiveButtonStyleConfiguration

            var body: some View {
                Button(role: configuration.role) {
                    isPresented = false
                    configuration.trigger()
                } label: {
                    configuration.label
                }
                .buttonStyle(FanousButtonStyle(configuration.role == .destructive ? .primary : .secondary, size: .tenFoot))
                .focused($focused)
                .onAppear { if configuration.role == .cancel { focused = true } }
            }
        }
    }
#endif
