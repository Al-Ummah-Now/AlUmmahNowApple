import AUNCoreBridge
import AUNDesign
import SwiftUI

/// "Is this right?" under a finding: right or wrong, who said so and when, and why. The same button again takes the
/// answer back.
struct FlagAnswerRow: View {
    @Environment(\.l10n) private var l10n
    let flag: ReviewFinding
    let model: ReviewModel
    @State private var reason: String?
    @State private var asksToDiscard = false

    private var isSaving: Bool { model.saving.contains(flag.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            BoardDivider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingMd) {
                    question
                    verdicts
                    status
                }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    question
                    verdicts
                    status
                }
            }
            if flag.answer == nil, let earlier = flag.earlierAnswer {
                Text(Self.earlier(earlier, l10n)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("answer-earlier")
            }
            if model.unsaved.contains(flag.id), !isSaving {
                Text(l10n("admin.answers.failed")).fanousFont(.label).foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("answer-failed")
            }
            if let answer = flag.answer { why(answer) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("answer-\(flag.id)")
    }

    private var question: some View {
        Text(l10n("admin.answers.question")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
    }

    private var verdicts: some View {
        HStack(spacing: FanousScale.spacingSm) {
            ForEach(FlagVerdict.allCases, id: \.self) { verdict in
                let isGiven = flag.answer?.verdict == verdict
                Button {
                    reason = nil
                    Task { await model.answer(flag.id, isGiven ? nil : verdict) }
                } label: {
                    Label(l10n("admin.answers.\(verdict.rawValue)"), systemImage: verdict == .right ? "checkmark" : "xmark")
                }
                .buttonStyle(FanousButtonStyle(isGiven ? .primary : .secondary))
                .accessibilityAddTraits(isGiven ? .isSelected : [])
                .accessibilityIdentifier("\(verdict.rawValue)-\(flag.id)")
            }
        }
        .fixedSize()
        .disabled(isSaving || model.session.isOffline)
    }

    @ViewBuilder private var status: some View {
        if isSaving {
            line(l10n("admin.answers.saving"))
        } else if let answer = flag.answer {
            line(answer.by.isMine ? l10n("admin.answers.saved") : answer.by.line(l10n))
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("answer-status")
    }

    @ViewBuilder private func why(_ answer: FlagAnswer) -> some View {
        if let written = reason {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                NoteField(
                    name: l10n("admin.answers.why.label"),
                    text: Binding {
                        written
                    } set: {
                        reason = $0
                    }
                )
                .accessibilityIdentifier("answer-why")
                HStack(spacing: FanousScale.spacingSm) {
                    Button(l10n("common.cancel")) {
                        if written == (answer.reason ?? "") { reason = nil } else { asksToDiscard = true }
                    }
                    .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("answer-why-cancel")
                    Button(l10n("admin.answers.save")) {
                        reason = nil
                        Task { await model.answer(flag.id, answer.verdict, reason: written) }
                    }
                    .buttonStyle(FanousButtonStyle(.primary)).disabled(model.session.isOffline)
                    .accessibilityIdentifier("answer-why-save")
                }
            }
            .discardQuestion(isAsked: $asksToDiscard) { reason = nil }
        } else {
            if let reason = answer.reason, !reason.isEmpty {
                Text(l10n("admin.answers.why", DisplayFormat.isolate(reason))).fanousFont(.body)
                    .foregroundStyle(Fanous.textPrimary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("answer-reason")
            }
            if answer.by.isMine {
                PlainAction(title: l10n(answer.reason == nil ? "admin.answers.why.add" : "admin.answers.why.change")) {
                    reason = answer.reason ?? ""
                }
                .disabled(isSaving || model.session.isOffline).accessibilityIdentifier("answer-why-add")
            }
        }
    }

    static func earlier(_ answer: FlagAnswer, _ l10n: L10n) -> String {
        l10n("admin.answers.earlier.\(answer.verdict.rawValue)", answer.by.at.map { Figures.day($0, l10n.language) } ?? "")
    }
}

extension AnsweredBy {
    func when(_ l10n: L10n) -> String { at.map { DisplayFormat.isolate(Figures.dayAndTime($0, l10n.language)) } ?? "" }

    /// "Answered by Amina Saleh, Dec 24, 2026 · 5:00 PM".
    func line(_ l10n: L10n) -> String {
        name(l10n.language).map { l10n("admin.answers.by", DisplayFormat.isolate($0), when(l10n)) }
            ?? l10n("admin.answers.bySomeone")
    }
}

/// How many findings are right, wrong or open, and that an answer changes nothing on the video.
struct AnswersIntro: View {
    @Environment(\.l10n) private var l10n
    let detail: ReviewDetail

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            if detail.item.escalate {
                Label(l10n("admin.answers.seniorOnly"), systemImage: "person.badge.shield.checkmark")
                    .foregroundStyle(Fanous.accent).accessibilityIdentifier("answers-senior")
            }
            Text(l10n(detail.findings.isEmpty ? "admin.answers.intro.none" : "admin.answers.intro"))
                .foregroundStyle(Fanous.textPrimary)
            if !detail.findings.isEmpty {
                Text(Self.count(detail, l10n)).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("answers-count")
            }
        }
        .fanousFont(.body).fixedSize(horizontal: false, vertical: true)
    }

    static func count(_ detail: ReviewDetail, _ l10n: L10n) -> String {
        l10n(
            "admin.answers.count", DisplayFormat.number(detail.count(.right), l10n.language),
            DisplayFormat.number(detail.count(.wrong), l10n.language),
            DisplayFormat.number(detail.unanswered, l10n.language))
    }
}

/// What is said of the check as a whole: the rest is wrong, something was missed or nothing was.
struct WholeAnswers: View {
    private struct Editing: Equatable {
        var draft: MissedFlag.Draft
        /// The one that is changed; nil for a new one.
        let missed: String?
        /// What the form opened with.
        let opened: MissedFlag.Draft

        init(draft: MissedFlag.Draft, missed: String? = nil) {
            self.draft = draft
            self.missed = missed
            opened = draft
        }
    }

    @Environment(\.l10n) private var l10n
    let detail: ReviewDetail
    let answers: ReviewAnswers
    let model: ReviewModel
    let play: ((Double) -> Void)?
    /// The player's position now; nil where nothing plays.
    let position: (() -> Double)?
    @State private var editing: Editing?
    @State private var asksToDiscard = false

    private var isBusy: Bool { model.isSavingWhole || model.session.isOffline }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            if let clean = answers.clean { nothingMissed(clean) }
            if let failure = model.wholeFailure {
                Text(failure).fanousFont(.label).foregroundStyle(Fanous.errorText).accessibilityIdentifier("missed-failed")
            }
            if editing == nil { buttons } else { form }
            if !answers.missed.isEmpty {
                Text(l10n("admin.missed.title")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(answers.missed) { missed in row(missed) }
            }
        }
    }

    private var buttons: some View {
        FlowLayout(spacing: FanousScale.spacingSm, lineSpacing: FanousScale.spacingSm) {
            if detail.unanswered > 1 {
                Button(l10n(detail.unanswered < detail.findings.count ? "admin.answers.restWrong" : "admin.answers.allWrong")) {
                    Task { await model.answerRestWrong() }
                }
                .accessibilityIdentifier("answers-all-wrong")
            }
            if detail.mayBeClean {
                Button(l10n("admin.missed.nothing")) { Task { await model.setClean(true) } }
                    .accessibilityIdentifier("answers-clean")
            }
            Button(l10n("admin.missed.open")) {
                model.wholeFailure = nil
                editing = Editing(draft: .init(atMs: now))
            }
            .accessibilityIdentifier("answers-missed")
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .disabled(isBusy)
    }

    private var now: Int? { position.map { Int($0() * 1000) } }

    private func nothingMissed(_ clean: AnsweredBy) -> some View {
        FlowLayout(spacing: FanousScale.spacingMd, lineSpacing: 0) {
            Label(Self.clean(clean, l10n), systemImage: "checkmark.seal").fanousFont(.body)
                .foregroundStyle(Fanous.textPrimary).fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
                .accessibilityIdentifier("answers-clean-said")
            PlainAction(title: l10n("admin.missed.takeBack")) { Task { await model.setClean(false) } }.disabled(isBusy)
                .accessibilityIdentifier("answers-clean-undo")
        }
    }

    static func clean(_ clean: AnsweredBy, _ l10n: L10n) -> String {
        guard !clean.isMine, let name = clean.name(l10n.language) else {
            return l10n("admin.missed.nothing.at", clean.when(l10n))
        }
        return l10n("admin.missed.nothing.by", DisplayFormat.isolate(name), clean.when(l10n))
    }

    // MARK: Something was missed

    @ViewBuilder private var form: some View {
        if let shown = editing {
            let draft = Binding {
                editing?.draft ?? shown.draft
            } set: {
                editing?.draft = $0
            }
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(l10n(shown.missed == nil ? "admin.missed.open" : "admin.missed.edit")).fanousFont(.label)
                    .foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                category(draft.category)
                if position != nil { time(draft.atMs) }
                NoteField(name: l10n("admin.missed.note"), text: draft.note).accessibilityIdentifier("missed-note")
                Text(l10n("admin.missed.childSafety")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("missed-child-safety")
                HStack(spacing: FanousScale.spacingSm) {
                    Button(l10n("common.cancel")) {
                        if shown.draft == shown.opened { leave() } else { asksToDiscard = true }
                    }
                    .buttonStyle(FanousButtonStyle(.secondary)).disabled(model.isSavingWhole)
                    .accessibilityIdentifier("missed-cancel")
                    Button(l10n("admin.answers.save")) {
                        Task { if await model.saveMissed(draft.wrappedValue, replacing: shown.missed) { editing = nil } }
                    }
                    .buttonStyle(FanousButtonStyle(.primary)).disabled(isBusy || shown.draft.category == nil)
                    .accessibilityIdentifier("missed-save")
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fanousMaterial(.card) { .rounded($0.md) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("missed-form")
            .discardQuestion(isAsked: $asksToDiscard) { leave() }
        }
    }

    private func leave() {
        model.wholeFailure = nil
        editing = nil
    }

    private func category(_ choice: Binding<String?>) -> some View {
        FlowLayout(spacing: FanousScale.spacingMd, lineSpacing: 0) {
            Text(l10n("admin.missed.category")).fanousFont(.body).foregroundStyle(Fanous.textPrimary).frame(minHeight: 44)
                .accessibilityHidden(true)
            Picker(l10n("admin.missed.category"), selection: choice) {
                Text(l10n("admin.missed.choose")).tag(String?.none)
                ForEach(MissedFlag.categories, id: \.self) { Text(AdminText.category($0, l10n)).tag(Optional($0)) }
            }
            .labelsHidden().pickerStyle(.menu).tint(Fanous.accent).fixedSize().frame(minHeight: 44)
            .accessibilityIdentifier("missed-category")
        }
    }

    private func time(_ at: Binding<Int?>) -> some View {
        FlowLayout(spacing: FanousScale.spacingLg, lineSpacing: 0) {
            Text(
                at.wrappedValue.map { l10n("admin.missed.at", DisplayFormat.isolate(AdminText.timecode($0, l10n))) }
                    ?? l10n("admin.missed.noTime")
            )
            .fanousFont(.body).foregroundStyle(Fanous.textPrimary).frame(minHeight: 44).accessibilityIdentifier("missed-time")
            PlainAction(title: l10n("admin.missed.takeTime")) { at.wrappedValue = now }
                .accessibilityIdentifier("missed-take-time")
            if at.wrappedValue != nil {
                PlainAction(title: l10n("admin.missed.clearTime")) { at.wrappedValue = nil }
                    .accessibilityIdentifier("missed-clear-time")
            }
        }
    }

    private func row(_ missed: MissedFlag) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(AdminText.category(missed.category, l10n)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            if let note = missed.note, !note.isEmpty {
                Text(note).fanousFont(.body).foregroundStyle(Fanous.textPrimary).fixedSize(horizontal: false, vertical: true)
            }
            Text(missed.by.isMine ? l10n("admin.missed.byMe", missed.by.when(l10n)) : missed.by.line(l10n))
                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: FanousScale.spacingLg, lineSpacing: 0) {
                if let at = missed.atMs {
                    Text(l10n("admin.missed.at", DisplayFormat.isolate(AdminText.timecode(at, l10n)))).fanousFont(.body)
                        .foregroundStyle(Fanous.textPrimary).frame(minHeight: 44)
                    if let play, let start = missed.playMs { PlayFrom(seconds: Double(start) / 1000, play: play) }
                }
                PlainAction(title: l10n("admin.missed.change")) {
                    model.wholeFailure = nil
                    editing = Editing(draft: missed.draft, missed: missed.id)
                }
                .disabled(isBusy).accessibilityIdentifier("missed-change-\(missed.id)")
                PlainAction(title: l10n("admin.missed.remove")) {
                    if editing?.missed == missed.id { editing = nil }
                    Task { await model.removeMissed(missed.id) }
                }
                .disabled(isBusy).accessibilityIdentifier("missed-remove-\(missed.id)")
            }
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.md) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("missed-\(missed.id)")
    }
}

/// What the check made of a review that waits for nobody: it only recorded, or let the video through.
struct CheckedByItself: View {
    @Environment(\.l10n) private var l10n
    let item: ReviewItem

    var body: some View {
        let lines = Self.lines(item, l10n)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .fanousFont(.body).foregroundStyle(Fanous.textPrimary).fixedSize(horizontal: false, vertical: true)
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fanousMaterial(.card) { .rounded($0.md) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("checked-by-itself")
        }
    }

    static func lines(_ item: ReviewItem, _ l10n: L10n) -> [String] {
        if item.passedByItself {
            guard let at = item.checkedAt else { return [l10n("admin.passed")] }
            return [l10n("admin.passed.at", DisplayFormat.isolate(Figures.dayAndTime(at, l10n.language)))]
        }
        guard item.isOnlyRecorded else { return [] }
        return [
            l10n("admin.recorded.nothingHeld"),
            l10n(item.route == "approve" ? "admin.recorded.wouldPass" : "admin.recorded.wouldHold"),
            l10n("admin.recorded.noDecision"),
        ]
    }
}

/// A few lines a reviewer writes, as long as the server keeps them.
private struct NoteField: View {
    private static let longest = 500
    let name: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(name).fanousFont(.label).foregroundStyle(Fanous.textPrimary).accessibilityHidden(true)
            TextField("", text: $text, axis: .vertical).lineLimit(2...6).textFieldStyle(.plain).fanousFont(.body)
                .foregroundStyle(Fanous.textPrimary).padding(FanousScale.spacingMd)
                .background { FanousSurfaceKind(kind: .page, shape: .rounded(14)) }
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Fanous.outline) }
                .accessibilityLabel(name)
                .onChange(of: text) { _, now in if now.count > Self.longest { text = String(now.prefix(Self.longest)) } }
        }
    }
}

/// A small action in a line of text, as high as a finger needs.
private struct PlainAction: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).fanousFont(.label).foregroundStyle(Fanous.accent).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
