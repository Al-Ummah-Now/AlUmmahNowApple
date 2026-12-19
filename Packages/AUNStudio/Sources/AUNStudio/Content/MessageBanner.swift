import AUNDesign
import SwiftUI

/// A short-lived message at the bottom of a screen.
struct MessageBanner: View {
    @Environment(\.l10n) private var l10n
    @Binding var message: (key: String, values: [String])?

    var body: some View {
        if let message {
            Text(text(message))
                .fanousFont(.label)
                .foregroundStyle(Fanous.textPrimary)
                .padding(FanousScale.spacingMd)
                .fanousMaterial(.raised) { .rounded($0.md) }
                .padding(FanousScale.spacingLg)
                .accessibilityIdentifier("message")
                .foregroundStyle(isError(message.key) ? Fanous.errorText : Fanous.textPrimary)
                .accessibilityHint(l10n("common.dismiss"))
                // Success messages leave after 5 s; errors stay until dismissed, so they are never missed. On fixtures
                // (UI tests) success messages stay too: a slow CI simulator can take longer than 5 s to look.
                .task(id: message.key + message.values.joined()) {
                    guard !isError(message.key), !Self.holdsMessages else { return }
                    try? await Task.sleep(for: .seconds(5))
                    self.message = nil
                }
                .onTapGesture { self.message = nil }
        }
    }

    private static let holdsMessages = UserDefaults.standard.bool(forKey: "AUNUseFixtures")

    private func isError(_ key: String) -> Bool {
        key.hasPrefix("studio.error.") || key.hasPrefix("studio.refusal.") || key.hasPrefix("studio.account.")
            || key == "studio.upload.error.limit"
    }

    private func text(_ message: (key: String, values: [String])) -> String {
        let numbers = message.values.map { Int($0).map { DisplayFormat.number($0, l10n.language) } ?? $0 }
        switch numbers.count {
        case 0: return l10n(message.key)
        case 1: return l10n(message.key, numbers[0])
        default: return l10n(message.key, numbers[0], numbers[1])
        }
    }
}
