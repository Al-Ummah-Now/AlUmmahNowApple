import AUNBrand
import Foundation

// What the review page says about each thing the check found: the words or the picture it is about, where they are,
// how sure the check was and which one held the video. The same rules as the web admin (AlUmmahNow
// `apps/admin-web/src/lib/review-flags.ts` and `lib/moderation/evidence.ts`).

/// A passage around the words a check marked in it.
public struct MarkedText: Hashable, Sendable {
    public var before = ""
    /// The marked words; empty when the check did not name them.
    public var words = ""
    public var after = ""
    /// Only the start of the passage was kept.
    public var isCut = false

    public var whole: String { before + words + after }

    public init(_ text: String) { before = text }

    /// Nil when the words are not in the text.
    public init?(_ text: String, marking words: String?) {
        guard let words, !words.isEmpty, let range = text.range(of: words, options: .literal) else { return nil }
        before = String(text[..<range.lowerBound])
        self.words = words
        after = String(text[range.upperBound...])
    }

    /// The words alone, where the text they are from is not known.
    public init(only words: String) { self.words = words }

    private static func bare(_ text: String) -> String {
        // Without vowel marks: `CharacterSet.letters` holds those too.
        let letters = text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
                .letterNumber, .otherNumber:
                true
            default: false
            }
        }
        return String(String.UnicodeScalarView(letters))
    }

    /// It was found in another text than the one there now. Either may be only a part of the other.
    public static func wasChanged(_ checked: String?, now: String?) -> Bool {
        let (a, b) = (bare(checked ?? ""), bare(now ?? ""))
        return !a.isEmpty && !b.isEmpty && !a.contains(b) && !b.contains(a)
    }
}

extension ReviewFinding {
    /// An older check kept only this much of a passage.
    private static let excerpt = 500
    /// The player starts a little before the words or the picture, so they are heard and seen in context.
    private static let lead = 3000

    public enum Sureness: String, Sendable { case very, fairly, unsure, weak }

    public var sureness: Sureness { score >= 0.85 ? .very : score >= 0.6 ? .fairly : score >= 0.3 ? .unsure : .weak }

    /// The passage with the words the finding is about; nil for a picture.
    public var words: MarkedText? {
        let text = text ?? ""
        if let quote, !quote.isEmpty { return MarkedText(text, marking: quote) ?? MarkedText(only: quote) }
        guard !text.isEmpty else { return nil }
        var passage = MarkedText(text)
        passage.isCut = text.utf16.count >= Self.excerpt
        return passage
    }

    /// Where in the video it is, in milliseconds.
    public struct Moment: Hashable, Sendable {
        public enum Kind: String, Sendable {
            case exact, about
            /// Somewhere in the passage that was checked.
            case passage
        }

        public var kind: Kind
        public var from: Int
        public var to: Int?
        /// Where to start playing.
        public var play: Int

        public init(kind: Kind, from: Int, to: Int? = nil, play: Int) {
            (self.kind, self.from, self.to, self.play) = (kind, from, to, play)
        }
    }

    public var moment: Moment? {
        guard let atMs else { return nil }
        let end = source == "transcript" ? endMs.flatMap { $0 > atMs ? $0 : nil } : nil
        if source == "transcript", quote?.isEmpty != false {
            return Moment(kind: .passage, from: atMs, to: end, play: atMs)
        }
        return Moment(kind: isAboutTime ? .about : .exact, from: atMs, to: end, play: max(0, atMs - Self.lead))
    }

    public enum Picture: Hashable, Sendable {
        /// A file of the review, read through ``ReviewServicing/media(_:key:)``.
        case stored(String)
        /// A published one at the brand's own address.
        case published(URL)
    }

    public var isAboutPicture: Bool { ["frame", "thumbnail", "image"].contains(source) }

    /// The picture that was checked; nil when it is not kept. An address of anybody else is never asked for.
    public var picture: Picture? {
        guard isAboutPicture, let mediaKey else { return nil }
        if mediaKey.hasPrefix("review/") { return .stored(mediaKey) }
        guard let url = URL(string: mediaKey), SafeInput.isSafeNetworkURL(url), url.port == nil, let host = url.host(),
            AppBrand.current.owns(host: host)
        else { return nil }
        return .published(url)
    }

    /// The title, description or tags were changed after this was found in them.
    public func wasFoundIn(anotherThan subject: ReviewSubject?) -> Bool {
        guard source == "metadata", let subject else { return false }
        let parts = [
            "title": subject.title, "description": subject.description, "tags": subject.tags.joined(separator: " "),
        ]
        // Without the field, the text is of the title, the description and the tags together.
        guard let field, let now = parts[field] else {
            return quote?.isEmpty == false && MarkedText.wasChanged(quote, now: parts.values.joined(separator: " "))
        }
        return MarkedText.wasChanged(text ?? quote, now: now) || (text?.isEmpty == false && now.isEmpty)
    }
}

/// What a category weighs (AlUmmahNow `packages/shared-types/src/video-review.ts`), for reviews that do not say which
/// finding held them.
private enum ReviewWeights {
    static let nsfw: Set<String> = ["sexual", "gore", "disturbing", "sexual_explicit_language", "S12"]
    static let escalated: Set<String> = ["violent_extremism", "child_safety", "S4", "S1"]
    /// A picture of one of these stays covered until it is asked for.
    static let covered = nsfw.union(["minor_present"])
    static let of: [String: Double] = [
        "sexual": 1, "gore": 1, "disturbing": 0.8, "minor_present": 0, "violent_extremism": 1, "child_safety": 1,
        "hate": 0.9, "sectarian_hate": 0.9, "harassment": 0.7, "charity_scam": 0.8, "spam": 0.5, "impersonation": 0.7,
        "misinfo_health": 0.6, "self_harm": 0.9, "sexual_explicit_language": 1, "religious_authenticity": 0,
    ]

    static func weighted(_ finding: ReviewFinding) -> Double { finding.score * (of[finding.category] ?? 0.6) }
}

extension ReviewDetail {
    /// Covered until an audited "Show": what the item says, or a picture among the findings that is of that kind.
    public var isSensitive: Bool {
        item.isSensitive || findings.contains { $0.isAboutPicture && ReviewWeights.covered.contains($0.category) }
    }

    /// The findings the hold rests on. The server names them; for a review from before it did, the strongest one of the
    /// kind the hold was for. None when the check let it through, or held it for another reason.
    public var decisive: Set<String> {
        guard item.route != "approve" else { return [] }
        let named = findings.filter { $0.isDecisive == true }
        guard named.isEmpty else { return Set(named.map(\.id)) }
        // A recitation is not counted against a video.
        let counted = findings.filter { $0.quranRef == nil }
        func strongest(_ isKind: (ReviewFinding) -> Bool) -> ReviewFinding? {
            counted.filter(isKind).max { ReviewWeights.weighted($0) < ReviewWeights.weighted($1) }
        }
        let top: ReviewFinding? =
            switch item.holdCause {
            case .nsfw: strongest { ReviewWeights.nsfw.contains($0.category) }
            case .escalation:
                strongest { ReviewWeights.escalated.contains($0.category) } ?? strongest { $0.category == "minor_present" }
            case .risk: strongest { ReviewWeights.weighted($0) > 0 }
            case .appeal, .budget, .checkFailed, nil: nil
            }
        return Set([top?.id].compactMap { $0 })
    }

    /// What held it first, then through the video, then what has no time.
    public var orderedFindings: [ReviewFinding] {
        let decisive = decisive
        return findings.sorted { a, b in
            let (first, second) = (decisive.contains(a.id), decisive.contains(b.id))
            if first != second { return first }
            if a.atMs != b.atMs { return (a.atMs ?? .max) < (b.atMs ?? .max) }
            return a.score > b.score
        }
    }
}
