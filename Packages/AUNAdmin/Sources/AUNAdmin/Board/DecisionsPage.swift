import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Everything a person decides, in one list with a filter by kind. On a wide screen the item lies beside the list.
struct DecisionsPage: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel
    let session: AdminSession
    let isWide: Bool

    private var decisions: DecisionsModel { model.decisions }

    var body: some View {
        let items = decisions.open
        Group {
            // With nothing to pick the list says why, across the whole page.
            if isWide, let item = decisions.beside {
                HStack(spacing: 0) {
                    list(items, picked: item.id).frame(width: 400)
                    Rectangle().fill(Fanous.divider).frame(width: 1).ignoresSafeArea(edges: .bottom)
                    DecisionPage(id: item.id, model: model, session: session).id(item.id)
                }
            } else {
                list(items, picked: nil)
            }
        }
        .fanousPage()
        .task { await decisions.load(ifOlderThan: 30) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-decisions")
    }

    private func list(_ items: [AdminDecision], picked: String?) -> some View {
        ScrollView {
            LazyVStack(spacing: FanousScale.spacingMd) {
                notes(items)
                ForEach(items) { item in row(item, isPicked: item.id == picked) }
                if decisions.hasMore, !items.isEmpty {
                    Text(l10n("admin.decisions.more")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .padding(.vertical, FanousScale.spacingSm).accessibilityIdentifier("decisions-more")
                }
                if decisions.kind == .videos { looked }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await decisions.load() }
        .safeAreaInset(edge: .top, spacing: 0) { filter }
    }

    /// The videos that need nobody, to answer what the check said about them.
    private var looked: some View {
        BoardCard(title: l10n("admin.queue.others"), icon: "checklist") {
            ForEach(ReviewTab.more, id: \.self) { tab in
                if tab != ReviewTab.more.first { BoardDivider() }
                BoardRow(title: l10n(tab.titleKey)) { model.show(.reviews(tab)) }
                    .accessibilityIdentifier("reviews-\(tab.rawValue)")
            }
        }
    }

    /// Why the list is short or empty: still loading, not readable, a check that is off, or nothing to do.
    @ViewBuilder private func notes(_ items: [AdminDecision]) -> some View {
        let check = decisions.kind?.check
        let state = check.flatMap(decisions.state)
        if let check, let state, state == .off || state == .recording { CheckNote(check: check, state: state, model: model) }
        if let failure = decisions.failure, items.isEmpty {
            FailureCard(failure: failure) { await decisions.load() }
        } else {
            ForEach(decisions.failed) { unread in
                UnreadLine(kind: unread.kind, failure: unread.failure) { await decisions.load(unread.kind) }
            }
            if items.isEmpty {
                if decisions.isWaiting {
                    LoadingCard()
                } else if decisions.failed.isEmpty, state != .off {
                    NothingCard(
                        icon: "checkmark.seal", title: l10n("admin.decisions.none"),
                        message: l10n(decisions.kind == nil ? "admin.decisions.none.message" : "admin.decisions.noneOfKind"))
                }
            }
        }
    }

    private var filter: some View {
        let all = ChoiceChips<AdminDecision.Kind?>.Choice(
            value: nil, title: l10n("admin.kind.all"), count: DisplayFormat.number(model.decisionCount, l10n.language),
            identifier: "kind-all")
        let kinds = decisions.kinds.map { kind in
            ChoiceChips<AdminDecision.Kind?>.Choice(
                value: kind, title: l10n(kind.titleKey), icon: kind.icon, count: count(kind),
                identifier: "kind-\(kind.rawValue)")
        }
        return ChoiceChips(choices: [all] + kinds, selection: Bindable(decisions).kind).background {
            FanousSurfaceKind(kind: .page, shape: .rect)
        }
    }

    private func count(_ kind: AdminDecision.Kind) -> String? {
        let count = decisions.count(kind)
        // A check that is off may still have older items waiting: then their number says more.
        if kind.check.flatMap(decisions.state) == .off, count ?? 0 == 0 { return l10n("admin.check.off") }
        return count.map { DisplayFormat.number($0, l10n.language) + (decisions.isAtLeast(kind) ? "+" : "") }
    }

    private func row(_ item: AdminDecision, isPicked: Bool) -> some View {
        Button {
            if isWide { decisions.picked = item.id } else { model.show(.decision(item.id)) }
        } label: {
            DecisionRow(item: item)
                .overlay {
                    if isPicked { RoundedRectangle(cornerRadius: 18).strokeBorder(Fanous.primary, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("decision-\(item.id)")
    }
}

/// One kind that could not be read, above the kinds that could.
private struct UnreadLine: View {
    @Environment(\.l10n) private var l10n
    let kind: AdminDecision.Kind
    let failure: AdminFailure
    let retry: () async -> Void

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            Image(systemName: failure.icon).accessibilityHidden(true)
            Text(l10n("admin.decisions.unread", l10n(kind.titleKey))).frame(maxWidth: .infinity, alignment: .leading)
            Button(l10n("common.retry")) { Task { await retry() } }.buttonStyle(FanousButtonStyle(.secondary))
        }
        .fanousFont(.label).foregroundStyle(Fanous.textSecondary)
        .accessibilityElement(children: .contain).accessibilityIdentifier("unread-\(kind.rawValue)")
    }
}

/// One item: what kind, what it is about, why, and how long it has waited.
private struct DecisionRow: View {
    @Environment(\.l10n) private var l10n
    let item: AdminDecision

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: item.kind.icon).font(.system(size: 13)).accessibilityHidden(true)
                Text(l10n(item.kind.titleKey))
                Spacer()
                if item.isLate() {
                    Text(l10n("admin.late")).foregroundStyle(Fanous.errorText)
                } else if let since = item.since {
                    Text(Figures.ago(since, .now, l10n.language)).foregroundStyle(Fanous.textMuted)
                }
            }
            .fanousFont(.caption).foregroundStyle(Fanous.accent)
            Text(item.name(l10n)).fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary).lineLimit(2)
            if let about = item.about(l10n) {
                Text(about).fanousFont(.label).foregroundStyle(Fanous.textSecondary).lineLimit(1)
            }
            if !item.reasons.isEmpty || item.reports > 1 { ReasonTags(item: item, limit: 2) }
            if item.isUnsent { UnsentLine() }
        }
        .multilineTextAlignment(.leading)
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// An email about the message failed.
struct UnsentLine: View {
    @Environment(\.l10n) private var l10n

    var body: some View {
        Label(l10n("admin.unsent"), systemImage: "exclamationmark.triangle").fanousFont(.label)
            .foregroundStyle(Fanous.errorText).accessibilityIdentifier("unsent")
    }
}

extension AdminDecision {
    /// What it is, whose, and where; nil when none of it is known.
    func about(_ l10n: L10n) -> String? {
        let person = by.isEmpty ? nil : kind == .approvals ? l10n("admin.askedBy", by) : by
        let line = DisplayFormat.meta(
            [what.map { l10n.reason("admin.item", $0) }, person, place == by ? nil : place, proposal], l10n.language)
        return line.isEmpty ? nil : line
    }
}

extension L10n {
    /// A name for a code of the server; one this app does not know yet is shown as words.
    func reason(_ group: String, _ code: String) -> String {
        let name = self("\(group).\(code)")
        guard name.hasPrefix("⟦") else { return name }
        return (code.split(separator: ".").last.map(String.init) ?? code).replacingOccurrences(of: "_", with: " ")
    }
}

struct ReasonTags: View {
    @Environment(\.l10n) private var l10n
    let item: AdminDecision
    /// Rows show the first ones only.
    var limit = Int.max

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(item.reasons.prefix(limit), id: \.self) { reason in tag(name(reason)) }
            if item.reports > 1 { tag(DisplayFormat.counted(item.reports, "admin.reports", l10n)) }
        }
    }

    private func name(_ reason: String) -> String {
        // The video check's categories have their names from the review page.
        reason.hasPrefix("videos.")
            ? AdminText.category(String(reason.dropFirst(7)), l10n) : l10n.reason("admin.why", reason)
    }

    private func tag(_ text: String) -> some View {
        Text(text).fanousFont(.caption).foregroundStyle(Fanous.textPrimary).padding(.horizontal, 9).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 11).fill(Fanous.divider))
    }
}

/// A check that is off or only records: what that means, and the way to its setting.
struct CheckNote: View {
    @Environment(\.l10n) private var l10n
    let check: AdminCheck.Kind
    let state: AdminCheck.State
    let model: BoardModel

    var body: some View {
        NothingCard(
            icon: state == .off ? "power" : "record.circle", title: l10n("admin.check.\(check.rawValue).\(state.rawValue)"),
            message: l10n("admin.check.\(check.rawValue).\(state.rawValue).message"), actionTitle: l10n("admin.check.open")
        ) { model.open(.checks) }
        .accessibilityIdentifier("check-note")
    }
}
