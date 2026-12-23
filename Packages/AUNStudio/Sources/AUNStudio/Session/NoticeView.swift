import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A message for the person, by L10n key.
public struct StudioNotice: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let key: String
    /// Says what went wrong; otherwise it only tells.
    public let isError: Bool
    /// Adds when the sign-in record of a deleted account is purged.
    public let purgeDays: Int?

    public init(_ key: String, isError: Bool = true, purgeDays: Int? = nil) {
        self.key = key
        self.isError = isError
        self.purgeDays = purgeDays
    }

    /// `DeletionBanner` shows these, in every state of every tab; screens with notices of their own leave them out.
    var isAboutDeletion: Bool { key.hasPrefix("studio.deleteAccount.") }

    static func from(_ error: any Error) -> StudioNotice? {
        if (error as? CoreError) == .cancelled { return nil }
        return StudioFailure.message(error).map { StudioNotice($0.key) }
    }
}

/// The current notice, if any, with a dismiss button.
struct NoticeView: View {
    @Environment(\.l10n) private var l10n
    @Bindable var session: StudioSession

    var body: some View {
        if let notice = session.notice {
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                Image(systemName: notice.isError ? "exclamationmark.circle" : "checkmark.circle").accessibilityHidden(true)
                Text(text(notice)).fanousFont(.label).frame(maxWidth: .infinity, alignment: .leading)
                Button(l10n("common.dismiss")) { session.notice = nil }.buttonStyle(.borderless).fanousFont(.label)
            }
            .fanousFont(.label)
            .foregroundStyle(notice.isError ? Fanous.errorText : Fanous.textPrimary)
            .padding(FanousScale.spacingMd)
            .fanousMaterial(.card) { .rounded($0.md) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("notice")
            .onAppear { AccessibilityNotification.Announcement(text(notice)).post() }
            .onChange(of: notice.id) { _, _ in AccessibilityNotification.Announcement(text(notice)).post() }
        }
    }

    private func text(_ notice: StudioNotice) -> String {
        guard let days = notice.purgeDays else { return l10n(notice.key) }
        let purge = l10n("studio.deleteAccount.donePurge", DisplayFormat.number(days, l10n.language))
        return "\(l10n(notice.key)) \(purge)"
    }
}

extension View {
    func uploadSignInPrompt(_ presented: Binding<Bool>, session: StudioSession) -> some View {
        modifier(UploadSignInPrompt(presented: presented, session: session))
    }
}

private struct UploadSignInPrompt: ViewModifier {
    @Environment(\.l10n) private var l10n
    @Binding var presented: Bool
    let session: StudioSession

    func body(content: Content) -> some View {
        content.alert(l10n("studio.error.signIn"), isPresented: $presented) {
            Button(l10n("studio.account.reauth")) { Task { await session.signIn() } }
            Button(l10n("common.cancel"), role: .cancel) {}
        }
    }
}
