import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Asks before something is done to a person or a channel, and for what it needs: a reason, a tier, words for the record.
/// It stays open until the server has taken it, so nothing written is lost.
struct AccountSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(CaptureMonitor.self) private var capture
    let action: AdminAccountAction
    let target: AccountTarget
    /// The tier they have, not offered again.
    var tier: String?
    let people: PeopleModel
    @State private var text = ""
    @State private var asksToDiscard = false
    @State private var choice: String?

    private var key: String { target.key(action) }
    /// The server refuses longer ones.
    private static let longest = 500
    private var written: String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.longest)) }
    private var isSending: Bool { people.action.sending != nil }
    private var isReady: Bool { (!action.isChosen || choice != nil) && (action.text != .always || !written.isEmpty) }
    private var isShort: Bool { !action.isChosen && action.text == .nothing }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    Text(l10n(key)).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                    Text(target.name).fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                    Text(l10n("\(key).about")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                choices
                if action.text != .nothing { field }
                if action == .warn {
                    Label(l10n("admin.person.warnEmail.\(people.emailLanguage(target).rawValue)"), systemImage: "envelope")
                        .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
            }
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .interactiveDismissDisabled(isSending || !written.isEmpty)
        .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
        .task {
            people.action.forgetRefusal()
            if action == .tier { await people.loadTiers() }
        }
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(iOS)
            .presentationDetents(isShort ? [.medium, .large] : [.large])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #else
            .frame(width: 480, height: isShort ? 300 : 520)
        #endif
        .adminPrivacy(capture)
        .accessibilityElement(children: .contain).accessibilityIdentifier("account-sheet")
    }

    /// Who will read the reason: the person themselves reads why they were banned.
    static func readerKey(_ action: AdminAccountAction) -> String {
        "admin.account.reads.\(action == .unverify ? "verify" : action.rawValue)"
    }

    @ViewBuilder private var choices: some View {
        switch action {
        case .warn:
            list(AdminAccountAction.warningReasons.map { AdminChoice(id: $0, name: l10n("admin.why.reports.\($0)")) })
        case .verify:
            list(AdminAccountAction.labelKinds.map { AdminChoice(id: $0, name: l10n("admin.channel.kind.\($0)")) })
        case .tier:
            FetchedContent(source: people.tiers, retry: { await people.loadTiers() }) { tiers in
                list(tiers.filter { $0.id != tier })
            }
        case .ban, .unban, .unverify, .suspend, .restore: EmptyView()
        }
    }

    private func list(_ options: [AdminChoice]) -> some View {
        VStack(spacing: 0) {
            ForEach(options) { option in
                if option != options.first { BoardDivider() }
                ChoiceRow(title: option.name, about: nil, selected: option.id == choice) { choice = option.id }
                    .accessibilityIdentifier("choice-\(option.id)")
            }
        }
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            let name = l10n(action.text == .always ? "admin.account.reason" : "admin.account.note")
            Text(name).fanousFont(.label).foregroundStyle(Fanous.textPrimary).accessibilityHidden(true)
            TextField("", text: $text, axis: .vertical).lineLimit(3...10).textFieldStyle(.plain).fanousFont(.body)
                .foregroundStyle(Fanous.textPrimary).padding(FanousScale.spacingMd)
                .background { FanousSurfaceKind(kind: .card, shape: .rounded(14)) }
                .accessibilityLabel(name).accessibilityIdentifier("account-text")
            Text(l10n(Self.readerKey(action))).fanousFont(.caption).foregroundStyle(Fanous.textMuted)
        }
    }

    private var buttons: some View {
        VStack(spacing: FanousScale.spacingSm) {
            RefusalLine(id: target.id, action: people.action)
            HStack(spacing: FanousScale.spacingMd) {
                Button {
                    if written.isEmpty { dismiss() } else { asksToDiscard = true }
                } label: {
                    Text(l10n("common.cancel")).frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("account-cancel")
                Button {
                    Task {
                        let done = await people.change(
                            action, of: target, choice: choice, text: written.isEmpty ? nil : written, l10n)
                        if done { dismiss() }
                    }
                } label: {
                    SendingLabel(isSending: isSending) { Text(l10n(key)) }.frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.primary)).disabled(!isReady).accessibilityIdentifier("account-send")
            }
            .disabled(isSending)
        }
        .frame(maxWidth: 560)
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity)
        .background { FanousSurfaceKind(kind: .raised, shape: .rect).ignoresSafeArea(edges: .bottom) }
    }
}
