import AUNCoreBridge
import AUNDesign
import SwiftUI

struct HeldCommentsSection: View {
    @Environment(\.l10n) private var l10n
    @State private var commentSheet: HeldCommentSheet?
    let model: DashboardModel

    var body: some View {
        DashboardSection(
            title: l10n("studio.home.held"), phase: model.heldPhase, empty: l10n("studio.home.heldEmpty"),
            identifier: "dashboard-held", retry: { Task { await model.loadHeld() } }
        ) {
            Text(l10n("studio.home.heldCount", DisplayFormat.count(model.held.total, l10n.language)))
                .fanousFont(.label).foregroundStyle(Fanous.accent)
            if model.isActingOnHeldComment {
                ProgressView().accessibilityLabel(l10n("common.loading"))
            }
            ForEach(model.held.items) { comment in
                HeldCommentRow(
                    comment: comment, isBusy: model.isActingOnHeldComment,
                    authorHidden: comment.authorUserID.map { model.hiddenAuthors.contains($0) } ?? false,
                    isRewritten: model.rewrittenComments.contains(comment.id),
                    approve: { actOnComment(comment, action: .moderate(.approve)) },
                    keepText: { actOnComment(comment, action: .moderate(.keepText)) },
                    present: { commentSheet = $0 })
            }
        }
        .sheet(item: $commentSheet) { sheet in
            HeldCommentActionSheet(sheet: sheet, act: actOnComment)
        }
    }

    private func actOnComment(_ comment: HeldComment, action: DashboardModel.CommentAction) {
        Task { await model.actOnHeldComment(comment, action: action) }
    }
}

enum HeldCommentSheet: Identifiable {
    case remove(HeldComment)
    case report(HeldComment)
    case hideAuthor(HeldComment)

    var id: String {
        switch self {
        case .remove(let comment): "remove-\(comment.id)"
        case .report(let comment): "report-\(comment.id)"
        case .hideAuthor(let comment): "hide-\(comment.id)"
        }
    }
}

struct HeldCommentRow: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let comment: HeldComment
    let isBusy: Bool
    let authorHidden: Bool
    let isRewritten: Bool
    let approve: () -> Void
    let keepText: () -> Void
    let present: (HeldCommentSheet) -> Void

    /// Approving a change means having read it, so a changed text is whole from the start.
    static func startsWhole(_ comment: HeldComment, isRewritten: Bool) -> Bool {
        isRewritten || comment.publicText != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: FanousScale.spacingXs) {
            // Not one element for VoiceOver: "Show more" has to be reached on its own.
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                heading.accessibilityElement(children: .combine)
                HeldCommentText(
                    text: comment.text, identifier: "held-text-\(comment.id)",
                    isWhole: Self.startsWhole(comment, isRewritten: isRewritten)
                )
                .foregroundStyle(Fanous.textPrimary)
                if let publicText = comment.publicText {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n("studio.held.publicText")).fanousFont(.caption)
                        HeldCommentText(
                            text: publicText, identifier: "held-public-text-\(comment.id)", isWhole: false)
                    }
                    .foregroundStyle(Fanous.textSecondary)
                    .padding(.leading, FanousScale.spacingMd)
                    .overlay(alignment: .leading) { Rectangle().fill(Fanous.textSecondary.opacity(0.4)).frame(width: 2) }
                }
                details.accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            actions
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("held-\(comment.id)")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(comment.authorName).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            if isRewritten {
                Text(l10n("studio.held.textChanged")).fanousFont(.caption).fontWeight(.semibold)
                    .foregroundStyle(Fanous.accent)
                    .fixedSize(horizontal: false, vertical: true)
            } else if comment.publicText != nil {
                Text(l10n("studio.held.editWaiting")).fanousFont(.caption).fontWeight(.semibold)
                    .foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(comment.displayTargetTitle(l10n.language)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            if comment.isHeldByModeration {
                Text(l10n("studio.held.platformHold")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
            if authorHidden {
                Text(l10n("studio.held.authorHidden")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
        }
    }

    private var actions: some View {
        Menu {
            if comment.canModerate {
                Button(l10n("studio.held.approve"), action: approve)
                    .accessibilityIdentifier("held-approve-\(comment.id)")
                if comment.publicText != nil {
                    Button(l10n("studio.held.keepText"), action: keepText)
                        .accessibilityIdentifier("held-keep-text-\(comment.id)")
                }
            }
            Button(l10n("studio.held.report")) { present(.report(comment)) }
            if comment.canModerate {
                Button(l10n("studio.held.remove"), role: .destructive) { present(.remove(comment)) }
            }
            if comment.authorUserID != nil && !authorHidden {
                Button(l10n("studio.held.hideAuthor"), role: .destructive) { present(.hideAuthor(comment)) }
            }
        } label: {
            Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(isBusy)
        .accessibilityLabel(l10n("studio.held.actions"))
        .accessibilityIdentifier("held-actions-\(comment.id)")
    }
}

/// A comment's first lines, always at their full height, with the rest one press away when there is more. `isWhole`
/// shows all of it from the start.
struct HeldCommentText: View {
    private static let lines = 3

    @Environment(\.l10n) private var l10n
    @State private var isOpen = false
    @State private var shortHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    let text: String
    let identifier: String
    let isWhole: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            words(limit: isWhole || isOpen ? nil : Self.lines)
                .accessibilityIdentifier(identifier)
                .background(alignment: .top) {
                    ZStack(alignment: .top) {
                        words(limit: Self.lines)
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { shortHeight = $0 }
                        words(limit: nil)
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullHeight = $0 }
                    }
                    .hidden()
                    .accessibilityHidden(true)
                }
            if !isWhole && fullHeight > shortHeight + 1 {
                Button {
                    isOpen.toggle()
                } label: {
                    Text(l10n(isOpen ? "studio.held.showLess" : "studio.held.showMore"))
                        .fanousFont(.label).foregroundStyle(Fanous.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(identifier)-more")
            }
        }
    }

    private func words(limit: Int?) -> some View {
        Text(text).fanousFont(.body).lineLimit(limit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HeldCommentActionSheet: View {
    @Environment(\.l10n) private var l10n
    let sheet: HeldCommentSheet
    let act: (HeldComment, DashboardModel.CommentAction) -> Void

    var body: some View {
        content
            #if os(macOS)
                .frame(minWidth: 480, minHeight: 360)
            #endif
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .remove(let comment):
            ConfirmSheet(
                title: l10n("studio.held.remove"), message: l10n("studio.held.removeMessage"),
                actionTitle: l10n("studio.held.remove")
            ) { act(comment, .moderate(.remove)) }
        case .hideAuthor(let comment):
            ConfirmSheet(
                title: l10n("studio.held.hideAuthor"), message: l10n("studio.held.hideMessage"),
                actionTitle: l10n("studio.held.hideAuthor")
            ) { act(comment, .hideAuthor) }
        case .report(let comment):
            HeldCommentReportSheet { reason, description in
                act(comment, .report(reason, description: description))
            }
        }
    }
}

struct HeldCommentReportSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @State private var reason: CommentReportReason?
    @State private var details = ""

    let submit: (CommentReportReason, String?) -> Void

    // The server validates the JavaScript string length.
    private static let detailsLimit = 5_000
    private var detailsTooLong: Bool { details.utf16.count > Self.detailsLimit }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(l10n("studio.held.reportReason"), selection: $reason) {
                        Text(l10n("studio.held.chooseReason")).tag(nil as CommentReportReason?)
                        ForEach(CommentReportReason.allCases, id: \.self) { reason in
                            Text(l10n("studio.held.reason.\(reason.rawValue)")).tag(Optional(reason))
                        }
                    }
                    TextField(
                        l10n("studio.held.reportDetails"), text: $details,
                        prompt: fanousPrompt(l10n("studio.held.reportDetails")), axis: .vertical
                    )
                    .lineLimit(3...6)
                    .fanousFormFieldAlignment()
                } footer: {
                    if detailsTooLong {
                        Text(
                            l10n(
                                "studio.error.held.detailsLength.\(DisplayFormat.pluralCategory(Self.detailsLimit, l10n.language))",
                                DisplayFormat.number(Self.detailsLimit, l10n.language))
                        )
                        .foregroundStyle(Fanous.errorText)
                    }
                }
                .studioRows()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            .navigationTitle(l10n("studio.held.report"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n("studio.held.sendReport")) {
                        guard let reason else { return }
                        let description = details.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                        submit(reason, description.isEmpty ? nil : description)
                    }
                    .disabled(reason == nil || detailsTooLong)
                }
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
    }
}
