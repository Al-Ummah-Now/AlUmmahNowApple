import SwiftUI

#if os(tvOS)
    /// A page's title on Apple TV: the first line of what scrolls. The system's bar there has no background and never
    /// moves, so a page that scrolled ran under its title.
    public struct TVPageTitle: View {
        private let title: String

        public init(_ title: String) { self.title = title }

        public var body: some View {
            Text(title)
                .fanousFont(.tvHero)
                .foregroundStyle(Fanous.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tv-page-title")
                // In a form it is a heading, not one of the raised rows.
                .listRowBackground(Color.clear)
        }
    }
#endif

extension View {
    /// The title in the system's bar. Not on Apple TV, where the page starts with a `TVPageTitle` instead.
    public func barTitle(_ title: String) -> some View {
        #if os(tvOS)
            self
        #else
            navigationTitle(title)
        #endif
    }
}
