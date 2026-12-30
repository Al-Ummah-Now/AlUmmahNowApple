import AUNCoreBridge
import AUNDesign
import SwiftUI

/// What a form does after the server said that this was too often (429): it keeps the text, says so, and asks the server
/// nothing until the time the answer named (`Retry-After`) is over. The person sends again; nothing is sent by itself.
struct SendPause {
    /// The words say "a minute": a longer time from the server does not hold the form back beyond that.
    static let longest = 60
    private var until: ContinuousClock.Instant?
    private let now: () -> ContinuousClock.Instant

    /// `now`: a time that only goes forward, so a corrected clock does not matter. Tests set their own.
    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) { self.now = now }

    var isOn: Bool { until.map { now() < $0 } ?? false }

    /// Whether `error` says that this was too often; the pause starts then.
    mutating func begins(after error: any Error) -> Bool {
        guard let refusal = (error as? CoreError)?.refusal, refusal.code == Refusal.rateLimited else { return false }
        until = refusal.retryAfter.map { now().advanced(by: .seconds(min(max($0, 0), Self.longest))) }
        return true
    }
}

/// The website's words for it, in the form beside the text that stays.
struct TooOftenText: View {
    @Environment(\.l10n) private var l10n

    var body: some View {
        let words = l10n("viewer.refusal.rateLimited")
        Text(words).fanousFont(.body).foregroundStyle(Fanous.errorText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("too-often")
            .onAppear { AccessibilityNotification.Announcement(words).post() }
    }
}
