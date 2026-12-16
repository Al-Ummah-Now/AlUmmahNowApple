import AUNDesign
import SwiftUI

/// A form section's title in the Fanous label role, in a line box that holds an English and an Arabic line alike, so
/// the card under it starts at the same height in both languages (the system header's Arabic line was taller).
struct FormHeader: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).fanousFont(.label).fanousSectionText().fanousLineBox(.label)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A form section's note, in the Fanous caption role.
struct FormFooter: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).fanousFont(.caption).fanousSectionText()
    }
}

extension View {
    /// Form rows on the raised card surface, as the cards elsewhere in Studio.
    func studioRows() -> some View { listRowBackground(Rectangle().fill(Fanous.surfaceRaised)) }
}
