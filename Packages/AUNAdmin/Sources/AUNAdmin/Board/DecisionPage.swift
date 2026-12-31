import AUNCoreBridge
import AUNDesign
import SwiftUI

/// One item with all it takes to decide it; the answers stay in reach at the bottom. A video in review has its own page,
/// with the player, the frames and the claim.
struct DecisionPage: View {
    @Environment(\.l10n) private var l10n
    @Environment(CaptureMonitor.self) private var capture
    let id: String
    let model: BoardModel
    let session: AdminSession

    var body: some View {
        if let (kind, ref) = AdminDecision.parse(id), kind == .videos {
            ReviewScreen(model: review(ref), capture: capture, isOffline: session.isOffline)
        } else {
            DecisionContent(id: id, model: model)
        }
    }

    private func review(_ ref: String) -> ReviewModel {
        let changed: () -> Void = { [weak model] in
            Task { [weak model] in
                await model?.decisions.load(.videos)
                await model?.loadOverview()
            }
        }
        return ReviewModel(
            id: ref, service: session.services.review, session: session, toasts: model.toasts, l10n: l10n,
            onUnavailable: { _ in changed() }, onChange: { _ in changed() })
    }
}

private struct DecisionContent: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.scenePhase) private var phase
    @Environment(CaptureMonitor.self) private var capture
    let id: String
    let model: BoardModel
    @State private var asks: AdminAnswer?
    @State private var video = DecisionVideo()

    private var decisions: DecisionsModel { model.decisions }

    var body: some View {
        let detail = decisions.detail(id)
        BoardPage(columns: false) {
            if detail.failure == .missing {
                NothingCard(
                    icon: "checkmark.seal", title: l10n("admin.decision.gone"), message: l10n("admin.decision.gone.message")
                )
                .accessibilityElement(children: .contain).accessibilityIdentifier("decision-gone")
            } else {
                if let item = detail.value ?? decisions.listed(id) {
                    DecisionFacts(item: item, decisions: decisions, site: model.site, video: video) { seconds in
                        play(item, seconds)
                    }
                }
                if let failure = detail.failure {
                    FailureCard(failure: failure) { await decisions.loadDetail(id) }
                } else if detail.value == nil {
                    LoadingCard()
                }
            }
        }
        // Answers come with the whole item: nobody decides from a row.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if detail.failure != .missing, let item = detail.value {
                AnswerBar(item: item, decisions: decisions) { answer in asks = answer }
            }
        }
        .sheet(item: $asks) { answer in
            if let item = detail.value { AnswerSheet(item: item, answer: answer, decisions: decisions) }
        }
        .onDisappear { video.close() }
        .onChange(of: id) { video.close() }
        .onChange(of: capture.screenshots) { video.close() }
        .onChange(of: capture.isCaptured) { video.close() }
        .onChange(of: phase) { _, now in
            if now == .background { video.close() } else if now != .active { video.player.pause() }
        }
        .task(id: l10n.language) {
            decisions.action.forgetRefusal()
            await decisions.loadDetail(id)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-decision")
    }

    private func play(_ item: AdminDecision, _ seconds: Double?) {
        video.open(at: seconds) { [decisions] in try await decisions.video(item) }
    }
}

/// What the item is, what was said about it, and what an answer would change.
private struct DecisionFacts: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    let item: AdminDecision
    let decisions: DecisionsModel
    let site: URL
    let video: DecisionVideo
    let play: (Double?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Label(l10n(item.kind.titleKey), systemImage: item.kind.icon).fanousFont(.label).foregroundStyle(Fanous.accent)
            Text(item.name(l10n)).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let about = item.about(l10n) {
                Text(about).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
            if !item.reasons.isEmpty { ReasonTags(item: item) }
        }
        if item.isUnsent { unsent }
        if item.isHeld {
            if !item.isWithheld { held }
        } else if item.videoID != nil {
            DecisionVideoView(video: video, picture: item.picture) { play(nil) }
        } else if let picture = item.picture {
            DecisionPicture(url: picture).id(picture)
        }
        if !item.evidence.isEmpty { evidence }
        if !item.changes.isEmpty { changes }
        facts
    }

    /// Sent to child safety: no picture and no video here, only where to look.
    private var held: some View {
        Label(l10n("admin.held"), systemImage: "hand.raised").fanousFont(.body).foregroundStyle(Fanous.errorText)
            .fixedSize(horizontal: false, vertical: true).padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { FanousSurfaceKind(kind: .raised, shape: .rounded(18)) }
            .accessibilityIdentifier("decision-held")
    }

    /// Which email about the message failed, and the way to send it again.
    private var unsent: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            UnsentLine()
            let failed = Set(item.unsent.map(\.email))
            ForEach(AdminDecision.Unsent.Email.allCases.filter(failed.contains), id: \.self) { email in
                Text(l10n("admin.unsent.\(email.rawValue)")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !failed.isEmpty, decisions.closed(item) == nil {
                Button(l10n("admin.answer.sendAgain")) { Task { await decisions.answer(item, .sendAgain, l10n) } }
                    .buttonStyle(FanousButtonStyle(item.answers.contains(.reply) ? .secondary : .primary))
                    .disabled(decisions.action.sending != nil).accessibilityIdentifier("answer-sendAgain")
            }
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { FanousSurfaceKind(kind: .raised, shape: .rounded(18)) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("decision-unsent")
    }

    private var evidence: some View {
        BoardCard(title: l10n("admin.evidence.\(item.kind.rawValue)"), icon: "quote.opening") {
            DividedRows(items: item.evidence) { line in
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 4) {
                        if line.isEarlier { EarlierText() }
                        if line.isNow {
                            Text(l10n("admin.flag.textNow")).fanousFont(.caption).foregroundStyle(Fanous.textMuted)
                        }
                        if let quote = line.quote, !quote.isEmpty {
                            // Words that are not in the text we have are shown by themselves, before it.
                            if let words = MarkedText(line.text, marking: quote) {
                                MarkedPassage(words: words, isQuoted: false)
                            } else {
                                MarkedPassage(words: MarkedText(only: quote), isQuoted: false)
                                if line.text != quote { words(line) }
                            }
                        } else {
                            words(line)
                        }
                        let time = item.videoID == nil ? line.seconds : nil
                        let source = [
                            line.by, time.map { l10n("admin.evidence.at", DisplayFormat.duration($0, l10n.language)) },
                        ]
                        if source.contains(where: { $0 != nil }) {
                            Text(DisplayFormat.meta(source, l10n.language)).fanousFont(.caption)
                                .foregroundStyle(Fanous.textMuted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if let said = line.said, !said.isEmpty { CheckSaid(sentence: said) }
                    if item.videoID != nil, let seconds = line.seconds { PlayFrom(seconds: seconds) { play($0) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func words(_ line: AdminDecision.Evidence) -> some View {
        Text(line.text.isEmpty ? line.reason.map { l10n.reason("admin.why", $0) } ?? "" : line.text)
            .fanousFont(.body).foregroundStyle(Fanous.textPrimary).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var changes: some View {
        BoardCard(title: l10n("admin.changes"), icon: "arrow.left.arrow.right") {
            DividedRows(items: item.changes) { change in
                VStack(alignment: .leading, spacing: 4) {
                    Text(change.name).fanousFont(.caption).foregroundStyle(Fanous.textMuted)
                    if change.before != change.after, change.before != .none {
                        Text(l10n("admin.change.from", change.before.text(l10n))).fanousFont(.label)
                            .foregroundStyle(Fanous.textSecondary)
                    }
                    Text(change.after.text(l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var facts: some View {
        BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
            if let proposal = item.proposal { FactLine(name: l10n("admin.fact.\(item.kind.rawValue)"), value: proposal) }
            if let since = item.since {
                FactLine(name: l10n("admin.fact.since"), value: Figures.ago(since, .now, l10n.language))
            }
            if let due = item.due {
                FactLine(
                    name: l10n("admin.fact.due"), value: Figures.ago(due, .now, l10n.language), isAlert: item.isLate())
            }
            if item.reports > 0 {
                FactLine(name: l10n("admin.fact.reports"), value: DisplayFormat.number(item.reports, l10n.language))
            }
            if let score = item.score {
                FactLine(name: l10n("admin.fact.score"), value: DisplayFormat.percent(score, l10n.language))
            }
            if let path = item.sitePath {
                BoardDivider()
                Button(l10n("admin.openOnSite")) { openURL(site.appending(path: "\(l10n.language.rawValue)/\(path)")) }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("open-on-site")
            }
        }
    }
}

extension AdminDecision.Change.Value {
    func text(_ l10n: L10n) -> String {
        switch self {
        case .none: l10n("admin.change.nothing")
        case .text(let text): text
        case .number(let number): DisplayFormat.number(number, l10n.language)
        case .percent(let share): DisplayFormat.percent(share, l10n.language)
        case .money(let amount, let currency): DisplayFormat.money(amount, currency: currency, l10n.language)
        case .flag(let flag): l10n(flag ? "admin.change.yes" : "admin.change.no")
        case .date(let date): Figures.dayAndTime(date, l10n.language)
        case .secret: l10n("admin.change.secret")
        }
    }
}

/// The answers, or why there are none; the reason an answer did not count stays above them.
private struct AnswerBar: View {
    @Environment(\.l10n) private var l10n
    let item: AdminDecision
    let decisions: DecisionsModel
    let ask: (AdminAnswer) -> Void

    var body: some View {
        let (first, more) = decisions.answers(item)
        VStack(spacing: FanousScale.spacingSm) {
            RefusalLine(id: item.id, action: decisions.action)
            if let closed = decisions.closed(item) {
                Label(l10n(closed), systemImage: "lock").fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("answers-closed")
            } else {
                HStack(spacing: FanousScale.spacingSm) {
                    // Closing alone is not what to do first: that is to send the email again.
                    ForEach(Array(first.enumerated()), id: \.element) { index, answer in
                        button(answer, isFirst: index == 0 && answer != .close)
                    }
                    if !more.isEmpty { menu(more) }
                }
                .disabled(decisions.action.sending != nil)
            }
        }
        // Its texts have no fixed height: on the Mac that, at no width, is the least height of the window.
        .frame(maxWidth: 760)
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity)
        .background { FanousSurfaceKind(kind: .raised, shape: .rect).ignoresSafeArea(edges: .bottom) }
    }

    private func give(_ answer: AdminAnswer) {
        if answer.isAskedAgain(item) || item.needs(answer) != .nothing {
            decisions.action.forgetRefusal()
            ask(answer)
        } else {
            Task { await decisions.answer(item, answer, l10n) }
        }
    }

    private func button(_ answer: AdminAnswer, isFirst: Bool) -> some View {
        Button {
            give(answer)
        } label: {
            Label(l10n("admin.answer.\(answer.rawValue)"), systemImage: answer.icon).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(FanousButtonStyle(isFirst ? .primary : .secondary))
        .accessibilityIdentifier("answer-\(answer.rawValue)")
    }

    private func menu(_ more: [AdminAnswer]) -> some View {
        Menu {
            ForEach(more, id: \.self) { answer in
                Button {
                    give(answer)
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

struct RefusalLine: View {
    @Environment(\.l10n) private var l10n
    let id: String
    let action: ServerAction

    var body: some View {
        if let refusal = action.refusal, refusal.id == id {
            Label(l10n(refusal.key), systemImage: "exclamationmark.triangle").fanousFont(.label)
                .foregroundStyle(Fanous.errorText)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("answer-refused")
        }
    }
}

/// Asks before an answer that takes something away, and for what an answer needs: a reply, a reason or a category. It
/// stays open until the server has taken the answer, so nothing written is lost.
private struct AnswerSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(CaptureMonitor.self) private var capture
    let item: AdminDecision
    let answer: AdminAnswer
    let decisions: DecisionsModel
    @State private var text = ""
    @State private var asksToDiscard = false
    @State private var choice: String?

    private var needs: AdminAnswer.Needs { item.needs(answer) }
    private var written: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isReady: Bool {
        switch needs {
        case .nothing, .textOrNothing: true
        case .text: !written.isEmpty
        case .choice: choice != nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                Text(l10n("admin.answer.\(answer.rawValue)")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(l10n("admin.answer.\(answer.rawValue).ask", item.name(l10n))).fanousFont(.body)
                    .foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
                if needs == .text || needs == .textOrNothing { field }
                if needs == .choice { choices }
                if answer.mayNeedSignIn(item) {
                    Label(l10n("admin.answer.signIn"), systemImage: "person.badge.key").fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                }
            }
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .interactiveDismissDisabled(decisions.action.sending != nil || !written.isEmpty)
        .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(iOS)
            .presentationDetents(needs == .nothing ? [.medium, .large] : [.large])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #else
            .frame(width: 480, height: needs == .nothing ? 280 : 420)
        #endif
        .adminPrivacy(capture)
        .accessibilityElement(children: .contain).accessibilityIdentifier("answer-sheet")
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            let name = l10n("admin.answer.\(answer.rawValue).\(needs == .text ? "text" : "optional")")
            Text(name).fanousFont(.label).foregroundStyle(Fanous.textPrimary).accessibilityHidden(true)
            TextField("", text: $text, axis: .vertical).lineLimit(4...12).textFieldStyle(.plain).fanousFont(.body)
                .foregroundStyle(Fanous.textPrimary).padding(FanousScale.spacingMd)
                .background { FanousSurfaceKind(kind: .card, shape: .rounded(14)) }
                .accessibilityLabel(name).accessibilityIdentifier("answer-text")
        }
    }

    private var choices: some View {
        VStack(spacing: 0) {
            ForEach(item.choices) { option in
                if option != item.choices.first { BoardDivider() }
                ChoiceRow(title: option.name, about: nil, selected: option.id == choice) { choice = option.id }
                    .accessibilityIdentifier("choice-\(option.id)")
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: FanousScale.spacingSm) {
            RefusalLine(id: item.id, action: decisions.action)
            HStack(spacing: FanousScale.spacingMd) {
                Button {
                    if written.isEmpty { dismiss() } else { asksToDiscard = true }
                } label: {
                    Text(l10n("common.cancel")).frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("answer-cancel")
                Button {
                    Task {
                        let given = await decisions.answer(
                            item, answer, text: written.isEmpty ? nil : written, choice: choice, l10n)
                        if given { dismiss() }
                    }
                } label: {
                    ZStack {
                        Text(l10n("admin.answer.\(answer.rawValue)")).opacity(decisions.action.sending == nil ? 1 : 0)
                        if decisions.action.sending != nil { ProgressView().accessibilityLabel(l10n("common.loading")) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.primary)).disabled(!isReady).accessibilityIdentifier("answer-send")
            }
            .disabled(decisions.action.sending != nil)
        }
        .frame(maxWidth: 560)
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity)
        .background { FanousSurfaceKind(kind: .raised, shape: .rect).ignoresSafeArea(edges: .bottom) }
    }
}

/// The item's picture, blurred until somebody asks to see it, as in the review page.
private struct DecisionPicture: View {
    @Environment(\.l10n) private var l10n
    let url: URL
    @State private var isShown = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            BlurredStill(url: url, isShown: isShown) {
                Image(systemName: "eye.slash").font(.system(size: 26)).foregroundStyle(Fanous.accent)
                    .accessibilityHidden(true)
                Text(l10n("admin.still")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(l10n(isShown ? "admin.still.hide" : "admin.still"))
        .accessibilityIdentifier("decision-picture")
    }
}
