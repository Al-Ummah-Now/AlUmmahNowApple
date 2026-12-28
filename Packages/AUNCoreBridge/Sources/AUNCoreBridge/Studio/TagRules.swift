import Foundation

/// The rules for typed, pasted and imported tags, the same in every app and on the server.
public enum TagRules {
    /// The longest tag, in UTF-16 units, as the server counts.
    public static let maxLength = 50
    public static let maxCount = 30

    // MARK: Reading text

    /// The tags in typed or pasted text, trimmed, in order. Long and repeated ones are still in it (see `adding`).
    public static func parse(_ text: String) -> [String] { scan(text).tags }

    /// How many places in the text end one tag and start another.
    public static func boundaries(in text: String) -> Int { scan(text).boundaries }

    private static func scan(_ text: String) -> (tags: [String], boundaries: Int) {
        var tags: [String] = []
        var boundaries = 0
        var current = String.UnicodeScalarView()
        var isHashed = false
        // A hash opens a tag at the start, after a space and after a separator; inside a word it is a letter.
        var canOpen = true

        func finish() -> Bool {
            let tag = clean(String(current))
            if !tag.isEmpty { tags.append(tag) }
            current = String.UnicodeScalarView()
            isHashed = false
            return !tag.isEmpty
        }

        for scalar in text.unicodeScalars {
            if isSeparator(scalar) {
                _ = finish()
                boundaries += 1
                canOpen = true
            } else if canOpen, isHash(scalar) {
                if finish() { boundaries += 1 }
                isHashed = true
            } else if isHashed, scalar == "_" {
                current.append(" ")
                canOpen = true
            } else {
                current.append(scalar)
                // A direction mark before a hash, as copied Arabic text has, does not hide it.
                if !isInvisible(scalar) { canOpen = isSpace(scalar) }
            }
        }
        _ = finish()
        return (tags, boundaries)
    }

    /// One tag without the spaces and invisible characters at its ends, and with single spaces inside.
    public static func clean(_ tag: String) -> String {
        let scalars = Array(tag.unicodeScalars)
        func isEdge(_ scalar: Unicode.Scalar) -> Bool { isSpace(scalar) || isInvisible(scalar) }
        guard let first = scalars.firstIndex(where: { !isEdge($0) }), let last = scalars.lastIndex(where: { !isEdge($0) })
        else { return "" }
        var result = String.UnicodeScalarView()
        var inSpace = false
        for scalar in scalars[first...last] {
            if isSpace(scalar) {
                if !inSpace { result.append(" ") }
                inSpace = true
            } else {
                result.append(scalar)
                inSpace = false
            }
        }
        return String(result)
    }

    /// What two spellings of one tag share: no case, tashkeel, tatweel or invisible characters.
    public static func key(_ tag: String) -> String {
        let scalars = tag.precomposedStringWithCanonicalMapping.unicodeScalars.filter { !isMark($0) && !isInvisible($0) }
        return clean(String(String.UnicodeScalarView(scalars))).lowercased()
    }

    public static func isTooLong(_ tag: String) -> Bool { tag.utf16.count > maxLength }

    /// A tag from elsewhere (a suggestion) that can be added as it is; nil when the rules would change more than its ends.
    public static func single(_ tag: String) -> String? {
        let tag = clean(tag)
        return parse(tag) == [tag] && !isTooLong(tag) ? tag : nil
    }

    /// Tags from a list, each trimmed, without empty and repeated ones.
    public static func cleaned(_ tags: [String]) -> [String] {
        var known: Set<String> = []
        return tags.map(clean).filter { !$0.isEmpty && known.insert(key($0)).inserted }
    }

    // MARK: Adding

    public enum Problem: Hashable, Sendable { case tooLong, tooMany }

    public struct Addition: Hashable, Sendable {
        /// The whole list after adding.
        public var tags: [String]
        public var added: [String] = []
        /// What could not be added, in the order it was written. Nothing is ever dropped without being here.
        public var left: [String] = []
        public var problems: Set<Problem> = []
    }

    public static func adding(_ new: [String], to tags: [String]) -> Addition {
        var result = Addition(tags: tags)
        var known = Set(tags.map(key))
        for tag in new.map(clean) where !tag.isEmpty && known.insert(key(tag)).inserted {
            if isTooLong(tag) {
                result.left.append(tag)
                result.problems.insert(.tooLong)
            } else if result.tags.count >= maxCount {
                result.left.append(tag)
                result.problems.insert(.tooMany)
            } else {
                result.tags.append(tag)
                result.added.append(tag)
            }
        }
        return result
    }

    // MARK: Characters

    /// Whether the text reads right to left: its first letter decides.
    public static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            return switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
            default: false
            }
        }
        return false
    }

    public static func isHash(_ scalar: Unicode.Scalar) -> Bool { scalar == "#" || scalar == "＃" }

    public static func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case ",", "،", ";", "؛", "\t", "\n", "\r", "\u{2028}", "\u{2029}": true
        default: false
        }
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar.properties.generalCategory == .control
    }

    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        // The tag characters that end some flag emoji are format characters too.
        guard scalar.value < 0xE0000 else { return false }
        return scalar.properties.generalCategory == .format && !(0x0600...0x0605).contains(scalar.value)
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0640, 0x0610...0x061A, 0x064B...0x0652, 0x0656...0x065F, 0x0670, 0x06D6...0x06DC, 0x06DF...0x06E8,
            0x06EA...0x06ED:
            true
        default: false
        }
    }
}
