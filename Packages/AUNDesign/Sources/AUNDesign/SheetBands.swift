#if os(iOS) || os(macOS)
    import SwiftUI

    /// The navigation stack of a sheet of one page. On the Mac the stack's title bar and buttons are drawn by the system, in
    /// plain grey between the theme's surfaces, so there the page stands alone and has `macSheetTitle` and `macSheetDone`.
    public struct SheetStack<Content: View>: View {
        private let content: Content

        public init(@ViewBuilder content: () -> Content) { self.content = content() }

        public var body: some View {
            #if os(macOS)
                content
            #else
                NavigationStack { content }
            #endif
        }
    }

    extension View {
        /// The title of a page in a `SheetStack`: in the system's bar on iPhone and iPad, in a band of ours on the Mac.
        public func fanousPageSheetTitle(_ title: String) -> some View {
            #if os(macOS)
                macSheetTitle(title)
            #else
                navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }
#endif

#if os(macOS)
    extension View {
        /// The surface of a Mac sheet's title and of its buttons: the same at both ends.
        public func sheetBand() -> some View {
            // The card's edge lets through what is behind it: the page that scrolls there.
            fanousMaterial(.card).background(Fanous.background)
        }

        /// A Mac sheet's title, above the page and always in sight.
        public func macSheetTitle(_ title: String) -> some View {
            safeAreaInset(edge: .top, spacing: 0) { MacSheetTitle(title) }
        }

        /// The one button of a Mac sheet that is only closed, at the end of the band below the page. Escape presses it too.
        public func macSheetDone(_ title: String, id: String, close: @escaping () -> Void) -> some View {
            macSheetFooter {
                Spacer(minLength: 0)
                MacSheetDone(title, id: id, close: close)
            }
        }

        /// A Mac sheet's buttons, in the band below the page.
        public func macSheetFooter(@ViewBuilder buttons: () -> some View) -> some View {
            let buttons = buttons()
            return safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: FanousScale.spacingSm) { buttons }
                    .padding(.horizontal, FanousScale.spacingLg)
                    .padding(.vertical, FanousScale.spacingSm)
                    .sheetBand()
            }
        }
    }

    /// The button that only closes a Mac sheet. Escape presses it too.
    public struct MacSheetDone: View {
        private let title: String
        private let id: String
        private let close: () -> Void

        public init(_ title: String, id: String, close: @escaping () -> Void) {
            self.title = title
            self.id = id
            self.close = close
        }

        public var body: some View {
            Button(title, action: close)
                .buttonStyle(FanousButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier(id)
        }
    }

    /// The title's band, for the sheets that lay out their own page.
    public struct MacSheetTitle: View {
        private let title: String

        public init(_ title: String) { self.title = title }

        public var body: some View {
            Text(title).fanousFont(.label).fontWeight(.semibold)
                .foregroundStyle(Fanous.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingMd)
                .sheetBand()
        }
    }
#endif

extension View {
    /// A text field on the Mac without the box AppKit draws, for a field that lies in a box of ours.
    @ViewBuilder public func withoutSystemFieldBox() -> some View {
        #if os(macOS)
            textFieldStyle(.plain)
        #else
            self
        #endif
    }

    /// `fanousFieldBox` on the Mac only: on iPhone and iPad the list's row is the field's box.
    @ViewBuilder public func macFieldBox() -> some View {
        #if os(macOS)
            textFieldStyle(.plain).fanousFieldBox()
        #else
            self
        #endif
    }

    /// The box of a field that lies on a sheet's page: a form's own box on the Mac, a raised control on iPhone and iPad.
    @ViewBuilder public func sheetFieldBox(vertical: CGFloat = 12) -> some View {
        #if os(macOS)
            macFieldBox()
        #else
            padding(.horizontal, 12).padding(.vertical, vertical).fanousMaterial(.control) { .rounded($0.md) }
        #endif
    }
}
