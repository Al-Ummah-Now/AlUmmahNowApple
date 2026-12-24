import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Everything a person decides, in one list with a filter by kind. On a wide screen the item lies beside the list.
struct DecisionsPage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel
    let isWide: Bool
    @State private var picked: String?

    var body: some View {
        Group {
            // With nothing to pick the list says why, across the whole page.
            if isWide, let item = pickedItem {
                HStack(spacing: 0) {
                    list.frame(width: 400)
                    Rectangle().fill(Fanous.divider).frame(width: 1).ignoresSafeArea(edges: .bottom)
                    DecisionPage(item: item, model: model).id(item.id)
                }
            } else {
                list
            }
        }
        .fanousPage()
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-decisions")
    }

    private var pickedItem: AdminDecision? { model.listed.first { $0.id == picked } ?? model.listed.first }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: FanousScale.spacingMd) {
                if let check, model.state(check) != .on { CheckNote(check: check, model: model) }
                if model.listed.isEmpty {
                    if check.map({ model.state($0) }) != .off {
                        NothingCard(
                            icon: "checkmark.seal", title: l10n("admin.decisions.none"),
                            message: l10n(model.kind == nil ? "admin.decisions.none.message" : "admin.decisions.noneOfKind"))
                    }
                } else {
                    ForEach(model.listed) { item in row(item) }
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { filter }
    }

    private var check: AdminCheck.Kind? { model.kind?.check }

    private var filter: some View {
        let all = ChoiceChips<AdminDecision.Kind?>.Choice(
            value: nil, title: l10n("admin.kind.all"), count: DisplayFormat.number(model.open.count, l10n.language),
            identifier: "kind-all")
        let kinds = model.access.kinds.map { kind in
            let isOff = kind.check.map { model.state($0) == .off } ?? false
            return ChoiceChips<AdminDecision.Kind?>.Choice(
                value: kind, title: l10n(kind.titleKey), icon: kind.icon,
                count: isOff ? l10n("admin.check.off") : DisplayFormat.number(model.count(kind), l10n.language),
                identifier: "kind-\(kind.rawValue)")
        }
        return ChoiceChips(choices: [all] + kinds, selection: $model.kind).background {
            FanousSurfaceKind(kind: .page, shape: .rect)
        }
    }

    private func row(_ item: AdminDecision) -> some View {
        let selected = isWide && item.id == pickedItem?.id
        return Button {
            if isWide { picked = item.id } else { model.show(.decision(item.id)) }
        } label: {
            DecisionRow(item: item, isLate: model.isLate(item), asOf: model.board.figures.asOf)
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 18).strokeBorder(Fanous.primary, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("decision-\(item.id)")
    }
}

/// One item: what kind, what it is about, why, and how long it has waited.
private struct DecisionRow: View {
    @Environment(\.l10n) private var l10n
    let item: AdminDecision
    let isLate: Bool
    let asOf: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: item.kind.icon).font(.system(size: 13)).accessibilityHidden(true)
                Text(l10n(item.kind.titleKey))
                Spacer()
                Text(isLate ? l10n("admin.late") : Figures.ago(item.since, asOf, l10n.language))
                    .foregroundStyle(isLate ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textMuted))
            }
            .fanousFont(.caption).foregroundStyle(Fanous.accent)
            Text(item.title).fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary).lineLimit(2)
            Text(DisplayFormat.meta([item.by, item.proposal], l10n.language)).fanousFont(.label)
                .foregroundStyle(Fanous.textSecondary).lineLimit(1)
            if !item.reasons.isEmpty || item.reports > 1 { ReasonTags(item: item) }
        }
        .multilineTextAlignment(.leading)
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ReasonTags: View {
    @Environment(\.l10n) private var l10n
    let item: AdminDecision

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(item.reasons, id: \.self) { reason in tag(l10n("admin.why.\(reason)")) }
            if item.reports > 1 { tag(DisplayFormat.counted(item.reports, "admin.reports", l10n)) }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).fanousFont(.caption).foregroundStyle(Fanous.textPrimary).padding(.horizontal, 9).padding(.vertical, 2)
            .background(Capsule().fill(Fanous.divider))
    }
}

/// A check that is off or only records: what that means, and the way to its setting.
struct CheckNote: View {
    @Environment(\.l10n) private var l10n
    let check: AdminCheck.Kind
    let model: BoardModel

    var body: some View {
        let state = model.state(check)
        NothingCard(
            icon: state == .off ? "power" : "record.circle", title: l10n("admin.check.\(check.rawValue).\(state.rawValue)"),
            message: l10n("admin.check.\(check.rawValue).\(state.rawValue).message"), actionTitle: l10n("admin.check.open")
        ) { model.open(.checks) }
        .accessibilityIdentifier("check-note")
    }
}

/// One item with all it takes to decide it; the answers stay in reach at the bottom.
struct DecisionPage: View {
    @Environment(\.l10n) private var l10n
    let item: AdminDecision
    let model: BoardModel
    @State private var asks: AdminAnswer?

    var body: some View {
        BoardPage(columns: false) {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Label(l10n(item.kind.titleKey), systemImage: item.kind.icon).fanousFont(.label).foregroundStyle(Fanous.accent)
                Text(item.title).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(item.by).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                if !item.reasons.isEmpty { ReasonTags(item: item) }
            }
            if [.videos, .appeals, .kids].contains(item.kind) { StillFrame() }
            if !item.evidence.isEmpty { evidence }
            facts
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { answers }
        .sheet(item: $asks) { answer in
            BoardConfirm(
                title: l10n("admin.answer.\(answer.rawValue)"), message: l10n("admin.answer.\(answer.rawValue).ask", item.title),
                actionTitle: l10n("admin.answer.\(answer.rawValue)")
            ) { model.answer(item, answer, l10n) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-decision")
    }

    private var evidence: some View {
        BoardCard(title: l10n("admin.evidence.\(item.kind.rawValue)"), icon: "quote.opening") {
            DividedRows(items: item.evidence) { line in
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.text).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    let source = [
                        line.by, line.seconds.map { l10n("admin.evidence.at", DisplayFormat.duration($0, l10n.language)) },
                    ]
                    if source.contains(where: { $0 != nil }) {
                        Text(DisplayFormat.meta(source, l10n.language)).fanousFont(.caption).foregroundStyle(Fanous.textMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var facts: some View {
        BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
            if let proposal = item.proposal { FactLine(name: l10n("admin.fact.\(item.kind.rawValue)"), value: proposal) }
            FactLine(
                name: l10n("admin.fact.since"), value: Figures.ago(item.since, model.board.figures.asOf, l10n.language))
            if let due = item.due {
                FactLine(
                    name: l10n("admin.fact.due"), value: Figures.ago(due, model.board.figures.asOf, l10n.language),
                    isAlert: model.isLate(item))
            }
            if item.reports > 0 {
                FactLine(name: l10n("admin.fact.reports"), value: DisplayFormat.number(item.reports, l10n.language))
            }
            if let score = item.score {
                FactLine(name: l10n("admin.fact.score"), value: DisplayFormat.percent(score, l10n.language))
            }
        }
    }

    private var answers: some View {
        VStack(spacing: FanousScale.spacingSm) {
            if item.needsSignIn {
                Label(l10n("admin.answer.signIn"), systemImage: "person.badge.key").fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            HStack(spacing: FanousScale.spacingSm) {
                ForEach(Array(item.kind.answers.enumerated()), id: \.offset) { index, answer in
                    Button {
                        model.answer(item, answer, l10n)
                    } label: {
                        Label(l10n("admin.answer.\(answer.rawValue)"), systemImage: answer.icon).lineLimit(1)
                            .minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FanousButtonStyle(index == 0 ? .primary : .secondary))
                    .accessibilityIdentifier("answer-\(answer.rawValue)")
                }
                if !item.kind.moreAnswers.isEmpty {
                    Menu {
                        ForEach(item.kind.moreAnswers, id: \.self) { answer in
                            Button {
                                asks = answer
                            } label: {
                                Label(l10n("admin.answer.\(answer.rawValue)"), systemImage: answer.icon)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).foregroundStyle(Fanous.textPrimary)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(l10n("admin.more")).accessibilityIdentifier("answer-more")
                }
            }
            .frame(maxWidth: 760)
        }
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity)
        .background { FanousSurfaceKind(kind: .raised, shape: .rect).ignoresSafeArea(edges: .bottom) }
    }
}

extension AdminAnswer: Identifiable {
    var id: String { rawValue }
}

/// Where the video plays, blurred until somebody asks to see it, as in the review page.
private struct StillFrame: View {
    @Environment(\.l10n) private var l10n

    var body: some View {
        ZStack {
            FanousSurfaceKind(kind: .raised, shape: .rounded(18))
            FanousMotif(.pattern).opacity(0.25).clipShape(RoundedRectangle(cornerRadius: 18))
            VStack(spacing: FanousScale.spacingSm) {
                Image(systemName: "eye.slash").font(.system(size: 26)).foregroundStyle(Fanous.accent).accessibilityHidden(true)
                Text(l10n("admin.still")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .accessibilityElement(children: .combine)
    }
}
