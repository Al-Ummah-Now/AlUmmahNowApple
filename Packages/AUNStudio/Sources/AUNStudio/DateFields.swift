import AUNDesign
import SwiftUI

extension View {
    /// The app's language and the Gregorian calendar for the date and time fields in this view. A sheet on the Mac does not
    /// pass its window's language on to them, and the calendar would be the device's.
    func dateFields(_ l10n: L10n) -> some View {
        environment(\.locale, l10n.language.locale).environment(\.calendar, DisplayFormat.gregorian)
    }
}
