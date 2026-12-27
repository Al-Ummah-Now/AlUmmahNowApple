import SwiftUI

/// How a row of a list looks on Apple TV: the theme's text at rest, on the card surface if asked, and the raised surface
/// with the focus ring when the remote is on it. The system's own look is a white pill, on which the theme's light and
/// gold words could not be read. Solid, not the hover tint: in one dark theme the tint left the quieter words under 4.5:1.
enum TVRowColors {
    static func focusedGround(_ theme: FanousTheme) -> FanousRGBA { theme.colors.surfaceRaised }
    /// The words of a row, and the quieter ones beside them (a count, the chosen value).
    static func texts(_ theme: FanousTheme) -> [FanousRGBA] { [theme.colors.textPrimary, theme.colors.textSecondary] }
    static func ring(_ theme: FanousTheme) -> FanousRGBA { theme.parts.buttonSecondaryFocus }
}

#if os(tvOS)
    private struct TVRowLook: ViewModifier {
        @Environment(\.fanous) private var theme
        @Environment(\.isFocused) private var focused
        /// How far the surface and the ring stand outside the words.
        let outset: CGSize
        var fullWidth = true
        var raised = false

        func body(content: Content) -> some View {
            let shape = FanousShape.rounded(theme.radius.md)
            content
                .foregroundStyle(Fanous.textPrimary)
                .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
                .background {
                    Group {
                        if focused {
                            shape.fill(Color(TVRowColors.focusedGround(theme)))
                        } else if raised {
                            shape.fill(Fanous.surface)
                        }
                    }
                    .padding(.horizontal, -outset.width).padding(.vertical, -outset.height)
                }
                .overlay {
                    if focused {
                        shape.strokeBorder(Color(TVRowColors.ring(theme)), lineWidth: 4)
                            .padding(.horizontal, -outset.width).padding(.vertical, -outset.height)
                    }
                }
                .contentShape(shape)
                .animation(.easeOut(duration: FanousScale.durationFast), value: focused)
        }
    }

    public enum TVRow {
        /// From a row's edge to its words: the system's own inset, so a title, a heading and plain text line up with them.
        static let inset: CGFloat = 20
        /// Over and under a row's words.
        static let padding: CGFloat = 14
    }

    /// A row that can be selected. `fanousListPage` gives it to every button and link of a list or form; `raised` for the
    /// rows of a form, which stand on their own surface.
    public struct TVRowButtonStyle: ButtonStyle {
        private let fullWidth: Bool
        private let raised: Bool

        public init(fullWidth: Bool = false, raised: Bool = false) {
            self.fullWidth = fullWidth
            self.raised = raised
        }

        public func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .padding(.vertical, fullWidth ? TVRow.padding : 0)
                .modifier(
                    TVRowLook(
                        outset: CGSize(width: fullWidth ? TVRow.inset : 0, height: 0), fullWidth: fullWidth, raised: raised)
                )
                .opacity(configuration.isPressed ? 0.8 : 1)
        }
    }

    /// Text the remote stops at: the same look, drawn around the words.
    private struct TVReadingTextStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.modifier(TVRowLook(outset: CGSize(width: TVRow.inset, height: TVRow.padding)))
        }
    }

    /// A switch as a row that says On or Off. The system's draws its words in the tint on the white pill.
    struct TVRowToggleStyle: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

        private struct Row: View {
            @Environment(\.l10n) private var l10n
            let configuration: ToggleStyleConfiguration

            var body: some View {
                Button {
                    configuration.isOn.toggle()
                } label: {
                    HStack {
                        configuration.label
                        Spacer()
                        Text(l10n(configuration.isOn ? "diagnostics.on" : "diagnostics.off"))
                            .foregroundStyle(Fanous.textSecondary)
                    }
                }
            }
        }
    }

    /// A choice as a row that opens its options on a page. The system's picker row and its options take no style, so they
    /// always came on the white pill.
    public struct TVPickerRow<Value: Hashable>: View {
        public struct Option: Identifiable {
            let title: String
            let value: Value
            public var id: Value { value }

            public init(_ title: String, _ value: Value) {
                self.title = title
                self.value = value
            }
        }

        private let title: String
        private let options: [Option]
        @Binding private var selection: Value

        public init(_ title: String, selection: Binding<Value>, options: [Option]) {
            self.title = title
            self.options = options
            _selection = selection
        }

        public var body: some View {
            NavigationLink {
                TVPickerPage(title: title, options: options, selection: $selection)
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(options.first { $0.value == selection }?.title ?? "").foregroundStyle(Fanous.textSecondary)
                    TVRowChevron()
                }
            }
        }
    }

    private struct TVPickerPage<Value: Hashable>: View {
        @Environment(\.dismiss) private var dismiss
        let title: String
        let options: [TVPickerRow<Value>.Option]
        @Binding var selection: Value

        var body: some View {
            List {
                TVPageTitle(title)
                ForEach(options) { option in
                    Button {
                        selection = option.value
                        dismiss()
                    } label: {
                        HStack {
                            Text(option.title)
                            Spacer()
                            if option.value == selection { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                    }
                    .accessibilityAddTraits(option.value == selection ? .isSelected : [])
                }
                .fanousRows()
            }
            .fanousListPage()
        }
    }

    /// The arrow at the end of a row that opens a page.
    public struct TVRowChevron: View {
        public init() {}

        public var body: some View {
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
        }
    }
#endif

extension View {
    /// Something to read in a list, which the remote stops at so that the list scrolls: the same focus look as a row that
    /// can be selected. Changes nothing off Apple TV.
    @ViewBuilder public func tvReadingRow() -> some View {
        #if os(tvOS)
            tvReading(TVRowButtonStyle(fullWidth: true, raised: true))
        #else
            self
        #endif
    }

    /// The same for text on a page that scrolls and is not a list. The look stands around the text and moves nothing.
    @ViewBuilder public func tvReadingText() -> some View {
        #if os(tvOS)
            tvReading(TVReadingTextStyle())
        #else
            self
        #endif
    }

    #if os(tvOS)
        /// The remote does not stop at text that is only `focusable`, but it does at a button. This one does nothing, so
        /// VoiceOver does not call it a button.
        private func tvReading(_ style: some ButtonStyle) -> some View {
            Button {
            } label: {
                self
            }
            .buttonStyle(style)
            .accessibilityRemoveTraits(.isButton)
        }
    #endif
}
