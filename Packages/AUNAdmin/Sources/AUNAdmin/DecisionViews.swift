import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Approve, Reject and Escalate, with ⌘⇧A, ⌘⇧R and ⌘⇧E on a keyboard (never a bare key, which a search field could
/// type). Offline every button says so and nothing is queued for later.
struct ActionBar: View {
    @Environment(\.l10n) private var l10n
    let model: ReviewModel
    let isOffline: Bool
    @Binding var isRejecting: Bool

    /// Nothing waits here and nothing was decided: no bar at all.
    private var isEmpty: Bool {
        model.message == nil && model.item.map { !$0.isOpen && $0.decision == nil } ?? true
    }

    var body: some View {
        if !isEmpty { bar }
    }

    private var bar: some View {
        VStack(spacing: FanousScale.spacingSm) {
            if let message = model.message {
                Text(message).fanousFont(.label).foregroundStyle(Fanous.errorText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("decision-message")
            }
            if isOffline {
                Label(l10n("admin.offline.decide"), systemImage: "wifi.slash").fanousFont(.label)
                    .foregroundStyle(Fanous.textSecondary).accessibilityIdentifier("offline-decide")
            }
            if let item = model.item, item.isOpen {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FanousScale.spacingSm) { buttons(item) }
                    VStack(spacing: FanousScale.spacingSm) { buttons(item) }
                }
                .disabled(isOffline || model.isDeciding)
            } else if let item = model.item, let decision = item.decision {
                Text(AdminText.decision(decision, by: item.decidedByName, l10n: l10n)).fanousFont(.label)
                    .foregroundStyle(Fanous.textSecondary).accessibilityIdentifier("decided")
            }
        }
        .padding(FanousScale.spacingMd)
        .background(Fanous.surface)
    }

    @ViewBuilder private func buttons(_ item: ReviewItem) -> some View {
        Button {
            Task { await model.decide(.approve) }
        } label: {
            Label(l10n("admin.action.approve"), systemImage: "checkmark.circle").frame(maxWidth: .infinity)
        }
        .buttonStyle(FanousButtonStyle(.primary))
        .keyboardShortcut("a", modifiers: [.command, .shift])
        .accessibilityHint(l10n(item.escalate ? "admin.action.approve.stepUp" : "admin.action.approve.hint"))
        .accessibilityIdentifier("approve")
        Button {
            isRejecting = true
        } label: {
            Label(l10n("admin.action.reject"), systemImage: "xmark.circle").frame(maxWidth: .infinity)
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .accessibilityIdentifier("reject")
        if !item.escalate {
            Button {
                Task { await model.decide(.escalate) }
            } label: {
                Label(l10n("admin.action.escalate"), systemImage: "arrow.up.circle").frame(maxWidth: .infinity)
            }
            .buttonStyle(FanousButtonStyle(.ghost))
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .accessibilityIdentifier("escalate")
        }
    }
}

/// Reject with a reason (the fixed, admin-managed list) and, if wanted, a note to the creator.
struct RejectSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let submit: (ReviewReason?, String) -> Void
    @State private var reason: ReviewReason?
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ReviewReason.allCases) { option in
                        Button {
                            reason = option
                        } label: {
                            HStack {
                                Text(l10n("admin.reason.\(option.rawValue)")).foregroundStyle(Fanous.textPrimary)
                                Spacer()
                                if reason == option {
                                    Image(systemName: "checkmark").foregroundStyle(Fanous.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        #if os(macOS)
                            .buttonStyle(.plain)
                        #endif
                        .accessibilityAddTraits(reason == option ? [.isSelected] : [])
                        .accessibilityIdentifier("reason-\(option.rawValue)")
                    }
                } header: {
                    Text(l10n("admin.sheet.reason")).fanousSectionText()
                        .accessibilityIdentifier("decision-reason-header")
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                Section {
                    TextField("", text: $note, prompt: fanousPrompt(l10n("admin.sheet.notePlaceholder")), axis: .vertical)
                        .accessibilityLabel(l10n("admin.sheet.noteOptional"))
                        .lineLimit(3...8)
                        .accessibilityIdentifier("decision-note")
                } header: {
                    Text(l10n("admin.sheet.noteOptional"))
                        .fanousSectionText()
                        .accessibilityIdentifier("decision-note-header")
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                Section {
                    Text(l10n("admin.sheet.creatorSees")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            .safeAreaInset(edge: .top, spacing: 0) { heading }
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetActions(cancelIdentifier: "sheet-cancel", hasDraft: !note.isEmpty) {
                Button(l10n("admin.sheet.send")) {
                    dismiss()
                    submit(reason, note)
                }
                .disabled(reason == nil)
                .accessibilityIdentifier("sheet-send")
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(macOS)
            .frame(width: 480, height: 600)
        #endif
    }

    private var title: String { l10n("admin.action.reject") }

    private var heading: some View {
        Text(title)
            .fanousFont(.title)
            .foregroundStyle(Fanous.textPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FanousScale.spacingLg)
            .background(Fanous.surface)
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("decision-title")
    }
}

/// The toast at the bottom of the window (Undo for 10 s).
struct ToastView: View {
    @Environment(\.l10n) private var l10n
    let center: ToastCenter

    var body: some View {
        if let toast = center.toast {
            HStack(spacing: FanousScale.spacingMd) {
                Text(toast.text).fanousFont(.label)
                    .foregroundStyle(toast.isError ? Fanous.errorText : Fanous.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let action = toast.actionTitle {
                    Button(action) { Task { await center.perform() } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .keyboardShortcut("z", modifiers: .command)
                        .accessibilityIdentifier("toast-action")
                }
                Button {
                    center.dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(l10n("common.dismiss"))
            }
            .padding(FanousScale.spacingMd)
            .fanousMaterial(.raised) { .rounded($0.md) }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 560)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("toast")
            .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
        }
    }
}
