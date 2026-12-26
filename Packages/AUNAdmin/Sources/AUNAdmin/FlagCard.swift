import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Everything the check found, each with what it is about.
struct FlagList: View {
    @Environment(\.l10n) private var l10n
    let detail: ReviewDetail
    let model: ReviewModel
    /// Nil where nothing can be played, or not before it is shown.
    let play: ((Double) -> Void)?
    /// The player's position now, for what the check missed.
    let position: (() -> Double)?
    @State private var showsAll = false

    /// A check of a long video can find a hundred frames.
    private static let first = 12

    var body: some View {
        let flags = detail.orderedFindings
        let decisive = detail.decisive
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            Text(l10n("admin.flags.title")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if flags.isEmpty {
                Text(l10n(Self.nothing(detail.item))).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("flags-none")
            }
            if let pictures = Self.pictures(detail.item, l10n) {
                Text(pictures).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("flags-pictures")
            }
            if detail.answers != nil { AnswersIntro(detail: detail) }
            ForEach(showsAll ? flags : Array(flags.prefix(Self.first))) { flag in
                FlagCard(
                    flag: flag, subject: detail.subject, held: decisive.contains(flag.id) ? held : nil,
                    takesAnswer: detail.answers != nil,
                    model: model, play: play)
            }
            if !showsAll, flags.count > Self.first {
                Button(l10n("admin.flags.more", DisplayFormat.number(flags.count - Self.first, l10n.language))) {
                    showsAll = true
                }
                .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("flags-more")
            }
            if let answers = detail.answers {
                WholeAnswers(detail: detail, answers: answers, model: model, play: play, position: position)
            }
        }
    }

    private var held: String { l10n(detail.item.isOnlyRecorded ? "admin.flag.wouldHold" : "admin.flag.held") }

    static func nothing(_ item: ReviewItem) -> String {
        if item.holdCause == .checkFailed || item.holdCause == .budget { return "admin.flags.unfinished" }
        return item.status == "checking" ? "admin.flags.notYet" : "admin.flags.none"
    }

    /// How many pictures were checked and why some were not; nil from a server that does not say, and for words alone.
    static func pictures(_ item: ReviewItem, _ l10n: L10n) -> String? {
        let (checked, skipped) = (item.picturesChecked ?? 0, item.picturesSkipped ?? 0)
        guard checked + skipped > 0 else { return nil }
        let line = DisplayFormat.counted(checked, "admin.flags.pictures", l10n)
        guard skipped > 0 else { return line }
        return line + " " + l10n("admin.flags.skipped", DisplayFormat.number(skipped, l10n.language))
    }
}

/// One thing the check found: the picture or the words it is about, when that is, how sure the check was and its own
/// sentence. Pictures and spoken words of a sensitive item stay covered until it is shown.
struct FlagCard: View {
    @Environment(\.l10n) private var l10n
    let flag: ReviewFinding
    let subject: ReviewSubject?
    /// What the hold rests on, in words; nil for any other flag.
    let held: String?
    /// False on a server that takes none.
    let takesAnswer: Bool
    let model: ReviewModel
    let play: ((Double) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            if let held {
                Label(held, systemImage: "hand.raised.fill").fanousFont(.label).foregroundStyle(Fanous.accent)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("flag-held")
            }
            if flag.isAboutPicture {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: FanousScale.spacingLg) {
                        picture.frame(width: 240)
                        facts.frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                        picture.frame(maxWidth: 420)
                        facts
                    }
                }
            } else {
                facts
            }
            if takesAnswer { FlagAnswerRow(flag: flag, model: model) }
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.md) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("flag-\(flag.id)")
    }

    @ViewBuilder private var picture: some View {
        if let picture = flag.picture {
            PrivateImage(
                reviewID: model.id, picture: picture, blurred: model.isBlurred, service: model.service, explains: true
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(model.isBlurred ? l10n("admin.flag.covered") : place)
        } else {
            PictureNote(text: l10n("admin.flag.noPicture")).clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AdminText.category(flag.category, l10n)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(DisplayFormat.meta([place, Self.sureness(flag, l10n)], l10n.language)).fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let moment = flag.moment { time(moment) }
            if let quran = flag.quranRef {
                Text(l10n("admin.flag.quran", DisplayFormat.isolate(quran))).fanousFont(.body)
                    .foregroundStyle(Fanous.textPrimary)
            } else if let words = flag.words {
                if flag.wasFoundIn(anotherThan: subject) { EarlierText() }
                if model.isBlurred, flag.source == "transcript" {
                    Text(l10n("admin.flag.covered")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("flag-covered")
                } else {
                    MarkedPassage(words: words)
                }
                if words.isCut {
                    Text(l10n("admin.flag.cut")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let sentence = flag.rationale, !sentence.isEmpty { CheckSaid(sentence: sentence) }
        }
    }

    private var place: String {
        if flag.source == "metadata", let field = flag.field.flatMap({ AdminText.optional("admin.flag.field.\($0)", l10n) }) {
            return field
        }
        return AdminText.optional("admin.source.\(flag.source)", l10n) ?? flag.source
    }

    private func time(_ moment: ReviewFinding.Moment) -> some View {
        FlowLayout(spacing: FanousScale.spacingMd, lineSpacing: 0) {
            Text(Self.time(moment, l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary).frame(minHeight: 44)
                .accessibilityIdentifier("flag-time")
            if let play { PlayFrom(seconds: Double(moment.play) / 1000, play: play) }
        }
    }

    /// "Very sure (91%)".
    static func sureness(_ flag: ReviewFinding, _ l10n: L10n) -> String {
        l10n("admin.flag.sure", l10n("admin.flag.sure.\(flag.sureness.rawValue)"), AdminText.percent(flag.score, l10n))
    }

    /// "0:24 to 0:29", "About 0:24" or "Somewhere from 0:00 to 1:10".
    static func time(_ moment: ReviewFinding.Moment, _ l10n: L10n) -> String {
        func clock(_ ms: Int) -> String { DisplayFormat.isolate(AdminText.timecode(ms, l10n)) }
        let range = moment.to.map { l10n("admin.flag.range", clock(moment.from), clock($0)) } ?? clock(moment.from)
        return moment.kind == .exact ? range : l10n("admin.flag.time.\(moment.kind.rawValue)", range)
    }
}

/// A checked passage in its own reading direction, with the flagged words marked in it: by weight, a line under them
/// and a tint, and told apart by VoiceOver too.
struct MarkedPassage: View {
    @Environment(\.fanous) private var theme
    @Environment(\.l10n) private var l10n
    let words: MarkedText
    var isQuoted = true

    var body: some View {
        Text(text).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, isQuoted ? FanousScale.spacingMd : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if isQuoted { Rectangle().fill(Fanous.outline).frame(width: 3).accessibilityHidden(true) }
            }
            .environment(\.layoutDirection, Self.isRightToLeft(words.whole) ? .rightToLeft : .leftToRight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words.whole)
            .accessibilityValue(words.words.isEmpty ? "" : l10n("admin.flag.marked", words.words))
            .accessibilityIdentifier("flag-words")
    }

    private var text: AttributedString {
        var marked = AttributedString(words.words)
        marked.inlinePresentationIntent = .stronglyEmphasized
        marked.swiftUI.backgroundColor = Color(theme.colors.accent).opacity(0.22)
        marked.swiftUI.underlineStyle = .single
        return AttributedString(words.before) + marked + AttributedString(words.after + (words.isCut ? "…" : ""))
    }

    /// By the first letter that has a direction, as the web's `dir="auto"`.
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFEFC).contains(scalar.value)
        }
        return false
    }
}

/// The flag was made before the text was changed.
struct EarlierText: View {
    @Environment(\.l10n) private var l10n

    var body: some View {
        Label(l10n("admin.flag.earlierText"), systemImage: "clock.arrow.circlepath").fanousFont(.caption)
            .foregroundStyle(Fanous.textSecondary).accessibilityIdentifier("flag-earlier-text")
    }
}

/// The check's own sentence. It writes in English only, and an Arabic page says so.
struct CheckSaid: View {
    @Environment(\.l10n) private var l10n
    let sentence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l10n(MarkedPassage.isRightToLeft(sentence) ? "admin.flag.said" : "admin.flag.saidInEnglish"))
                .fanousFont(.caption).foregroundStyle(Fanous.textMuted)
            Text(sentence).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("flag-said")
    }
}

/// In the place of a picture that cannot be shown: why.
struct PictureNote: View {
    let text: String

    var body: some View {
        Text(text).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).multilineTextAlignment(.center)
            .padding(FanousScale.spacingMd)
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(Fanous.surfaceRaised)
            .accessibilityIdentifier("flag-no-picture")
    }
}
