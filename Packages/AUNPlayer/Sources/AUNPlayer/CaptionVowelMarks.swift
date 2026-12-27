import Foundation

/// Where the caption font "With vowel marks" may draw.
///
/// The font (Tashkeel Captions) adds vowel marks to plain Arabic as it draws it, and sometimes gets one wrong. In Quran
/// text a wrong mark is serious, so Quran text never reaches the font: these runs say which parts of a cue it draws, and
/// everything else keeps the usual caption font, with exactly the marks in the text.
///
/// Quran text in a cue is:
/// - what stands between the Quran brackets ﴿ ﴾, as recognized verses are served, with the reference that follows. A
///   bracket left open runs on into the next cues until it closes; one that never closes runs to the end of its cue.
/// - the whole cue, when it is credited to Quran Foundation or written with the Quran's own signs but has no brackets, or
///   when its first bracket closes text that was never opened.
///
/// The same rule and the same test lines are in the website (caption-vowel-marks.ts) and the other apps.
enum CaptionVowelMarks {
    struct Cue {
        var text: String
        /// The cue came with Quran Foundation's credit (already taken off the text).
        var credited = false
    }

    static func isArabic(language: String) -> Bool {
        language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() == "ar"
    }

    /// The runs the font draws in each cue of an Arabic track, in the track's order, as offsets of Unicode scalars.
    static func runs(in cues: [Cue]) -> [[Range<Int>]] {
        let texts = cues.map { Array($0.text.unicodeScalars) }
        // The last cue that closes a bracket: one left open after it never closes
        let lastClose = texts.lastIndex { $0.contains(close) } ?? -1
        var isOpen = false
        return cues.indices.map { index in
            let text = texts[index]
            let first = text.first { $0 == open || $0 == close }
            if first == nil, !isOpen, cues[index].credited || text.contains(where: isQuranSign) { return [] }
            let isReversed = !isOpen && first == close
            var runs: [Range<Int>] = []
            var at = 0
            while at < text.count {
                let next = text[at...].firstIndex(of: isOpen ? close : open)
                if !isOpen, !isReversed { runs += arabicRuns(text, at..<(next ?? text.count)) }
                guard let next else { break }
                at = next + 1
                if isOpen { at = endOfReference(text, from: at) }
                isOpen.toggle()
            }
            if isOpen, index >= lastClose { isOpen = false }
            // Signs of the Quran outside the brackets too: which words they belong to is not known
            return runs.contains { text[$0].contains(where: isQuranSign) } ? [] : runs
        }
    }

    private static let open: Unicode.Scalar = "\u{FD3F}"
    private static let close: Unicode.Scalar = "\u{FD3E}"

    /// Signs only the Quran's own spelling has: pause marks, small letters, alef wasla, open tanween.
    private static func isQuranSign(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x06D6...0x06ED, 0x0671, 0x08F0...0x08F3: true
        default: false
        }
    }

    private static func isArabicLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0620...0x063F, 0x0641...0x064A, 0x066E...0x0670, 0x0672...0x06D3: true
        default: false
        }
    }

    /// Other scripts and digits keep the caption's own font.
    private static func isOther(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "\u{00C0}"..."\u{024F}", "<", ">", "&": true
        default: false
        }
    }

    private static func arabicRuns(_ text: [Unicode.Scalar], _ range: Range<Int>) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        func add(_ part: Range<Int>) {
            var (start, end) = (part.lowerBound, part.upperBound)
            while start < end, text[start].properties.isWhitespace { start += 1 }
            while end > start, text[end - 1].properties.isWhitespace { end -= 1 }
            if text[start..<end].contains(where: isArabicLetter) { runs.append(start..<end) }
        }
        var start = range.lowerBound
        for index in range where isOther(text[index]) {
            add(start..<index)
            start = index + 1
        }
        add(start..<range.upperBound)
        return runs
    }

    /// The end of the `(…)` or `[…]` that follows a verse, or `from` when there is none.
    private static func endOfReference(_ text: [Unicode.Scalar], from: Int) -> Int {
        guard let start = text[from...].firstIndex(where: { $0 != " " && $0 != "\t" }) else { return from }
        let ends: (Unicode.Scalar, Unicode.Scalar)
        switch text[start] {
        case "(": ends = ("(", ")")
        case "[": ends = ("[", "]")
        default: return from
        }
        guard let end = text[(start + 1)...].firstIndex(where: { $0 == ends.0 || $0 == ends.1 || $0 == "\n" }),
            text[end] == ends.1
        else { return from }
        return end + 1
    }
}
