import AUNCoreBridge
import Foundation

/// Why a file is likely the one a failed video was first uploaded from, strongest first (Desktop's ReuploadMatchReason).
public enum ReuploadMatchReason: String, Sendable, Hashable {
    /// The name and the file size the server kept are the same.
    case nameAndSize
    /// The file has the name the video was first uploaded with.
    case filename
    /// The file's name is the video's title (in any of its languages).
    case title
    /// Only the file size the server kept is the same.
    case size
}

/// A file of a searched list, with how well it fits the video and the search (Desktop's ReuploadFileHit).
public struct ReuploadFileHit: Hashable, Sendable {
    public var url: URL
    public var size: Int64
    /// Its folder from the searched one ("" when it is right in it).
    public var folder: String
    public var score: Int
    public var reason: ReuploadMatchReason?
}

/// A picked file compared with the video it is meant for. Mobile pickers cannot be searched by name, so the check comes
/// after the pick: a file that does not look like the video's is warned about, never refused.
public struct ReuploadCheck: Hashable, Sendable {
    public var reason: ReuploadMatchReason?
    /// The server kept the original size and this file's is another.
    public var sizeDiffers: Bool
    /// The video's file name or title is known and this file's name is neither (its size does not vouch for it).
    public var nameDiffers: Bool
    public var warn: Bool { sizeDiffers || nameDiffers }
}

/// Desktop's re-upload matching (AlUmmahNowDesktop `ReuploadFolderScanner.Key`, `ReuploadFileSearch`), shared word for
/// word so a file is judged the same on every platform: names compared as people write them (case, spacing,
/// punctuation, Arabic diacritics and tatweel, the forms of alef, ya, ta marbuta, hamza seats and kaf, Arabic and
/// Persian digits aside), files ranked by the original name, the title, the kept size, then the words searched.
public enum ReuploadMatcher {
    /// What to look for: the original file name (with its extension), else the title in `language`, else the title.
    public static func lookFor(_ video: StudioVideo, language: AppLanguage) -> (text: String, isFileName: Bool) {
        if let name = originalName(video) { return (name, true) }
        return (video.displayTitle(language).trimmingCharacters(in: .whitespacesAndNewlines), false)
    }

    /// The search a folder starts with (Desktop's InitialQuery): the original name without its extension, else the title.
    public static func initialQuery(_ video: StudioVideo, language: AppLanguage) -> String {
        if let name = video.originalFilename?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            let stem = stemOf(name).trimmingCharacters(in: .whitespaces)
            if !stem.isEmpty { return stem }
        }
        return video.displayTitle(language).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The original file name as the creator would see it, or nil when the API did not keep it.
    public static func originalName(_ video: StudioVideo) -> String? {
        guard let name = video.originalFilename?.trimmingCharacters(in: .whitespaces), !stemOf(name).isEmpty else { return nil }
        return name
    }

    /// A name as it is compared: compatibility-normalized, lower case, without Arabic diacritics or tatweel, Arabic and
    /// Persian digits as 0–9, every run of punctuation, symbols and spaces as one space, trimmed.
    public static func normalize(_ text: String?) -> String {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var out = String.UnicodeScalarView()
        var space = false
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category == .nonspacingMark || category == .enclosingMark || scalar.value == 0x0640 { continue }
            var c = scalar
            if (0x0660...0x0669).contains(scalar.value) {
                c = Unicode.Scalar(0x30 + scalar.value - 0x0660)!
            } else if (0x06F0...0x06F9).contains(scalar.value) {
                c = Unicode.Scalar(0x30 + scalar.value - 0x06F0)!
            }
            if isLetterOrDigit(c) {
                if space && !out.isEmpty { out.append(" ") }
                space = false
                out.append(contentsOf: String(c).lowercased().unicodeScalars)
            } else {
                space = true
            }
        }
        return String(out)
    }

    private static func isLetterOrDigit(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: true
        default: false
        }
    }

    /// A name as it is matched: `normalize`, then the Arabic letters people write either way folded into one
    /// (أ إ آ ٱ as ا, ى ی ئ as ي, ة as ه, ؤ as و, ک as ك), so «خطبة» finds «خطبه» and «إيمان» finds «ايمان».
    public static func key(_ text: String?) -> String {
        let folded = normalize(text).unicodeScalars.map { (s: Unicode.Scalar) -> Character in
            switch s {
            case "أ", "إ", "آ", "ٱ": "ا"
            case "ى", "ی", "ئ": "ي"
            case "ة": "ه"
            case "ؤ": "و"
            case "ک": "ك"
            default: Character(s)
            }
        }
        return String(folded)
    }

    /// The video's titles as they are matched (every language), blanks left out.
    public static func titles(of video: StudioVideo) -> Set<String> {
        var all = [video.title]
        if let t = video.titleLocalized { all += [t.en, t.ar].compactMap { $0 } }
        return Set(all.map(key).filter { !$0.isEmpty })
    }

    /// The searched words, as names are matched, each once (in order).
    public static func words(_ query: String?) -> [String] {
        var seen = Set<String>()
        return key(query).split(separator: " ").map(String.init).filter { seen.insert($0).inserted }
    }

    /// Compares a picked file (`name` with its extension, `size` in bytes, 0 or less when unknown) with `video`.
    public static func check(_ video: StudioVideo, name: String, size: Int64) -> ReuploadCheck {
        let stem = key(stemOf(name))
        let original = video.originalFilename.map { key(stemOf($0)) } ?? ""
        let titles = titles(of: video)
        let byFilename = !original.isEmpty && stem == original
        let byTitle = !stem.isEmpty && titles.contains(stem)
        let known = video.fileSize.flatMap { $0 > 0 ? $0 : nil }
        let bySize = known != nil && size > 0 && known == size
        let sizeDiffers = known != nil && size > 0 && known != size
        let nameKnown = !original.isEmpty || !titles.isEmpty
        let nameDiffers = nameKnown && !byFilename && !byTitle && !bySize
        return ReuploadCheck(
            reason: reason(byFilename, byTitle, bySize), sizeDiffers: sizeDiffers, nameDiffers: nameDiffers)
    }

    /// The files that fit `query`, best first (Desktop's `ReuploadFileSearch.Rank`). An empty search lists every file. A
    /// file fits when its name (or, for half as much, its folder's) has half the searched words at least, or when it is
    /// likely the video's file (same name or size).
    public static func rank(_ files: [(url: URL, size: Int64)], video: StudioVideo, query: String?, root: URL? = nil)
        -> [ReuploadFileHit]
    {
        let words = words(query)
        let original =
            video.originalFilename.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : key(stemOf($0)) } ?? ""
        let titles = titles(of: video)
        let titleWords = titles.map { $0.split(separator: " ").map(String.init) }
        let known = video.fileSize.flatMap { $0 > 0 ? $0 : nil }
        var hits: [ReuploadFileHit] = []
        for (url, size) in files {
            let stem = key(url.deletingPathExtension().lastPathComponent)
            let folder = relativeFolder(root, url)
            let folderKey = key(folder)
            let byFilename = !original.isEmpty && stem == original
            let byTitle = !stem.isEmpty && titles.contains(stem)
            let bySize = known == size
            var found = 0.0
            for w in words {
                if stem.contains(w) { found += 1 } else if folderKey.contains(w) { found += 0.5 }
            }
            let coverage = words.isEmpty ? 0 : found / Double(words.count)
            // Half the searched words at least, so each word typed narrows the list; a likely file always stays
            if !words.isEmpty && coverage < 0.5 && !(byFilename || byTitle || bySize) { continue }
            let stemWords = Set(stem.split(separator: " ").map(String.init))
            let titleShare =
                titleWords.map { t in t.isEmpty ? 0 : Double(t.filter(stemWords.contains).count) / Double(t.count) }.max() ?? 0
            var score = (byFilename ? 2000 : 0) + (byTitle ? 1500 : 0) + (bySize ? 1000 : 0)
            score += Int((400 * coverage).rounded()) + Int((200 * titleShare).rounded())
            // A name that starts as searched comes before one that only has it
            if let first = words.first, stem.hasPrefix(first) { score += 20 }
            hits.append(
                ReuploadFileHit(url: url, size: size, folder: folder, score: score, reason: reason(byFilename, byTitle, bySize)))
        }
        return hits.sorted {
            if ($0.reason == .nameAndSize) != ($1.reason == .nameAndSize) { return $0.reason == .nameAndSize }
            return $0.score != $1.score
                ? $0.score > $1.score
                : $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    private static func reason(_ byFilename: Bool, _ byTitle: Bool, _ bySize: Bool) -> ReuploadMatchReason? {
        if (byFilename || byTitle) && bySize { return .nameAndSize }
        if byFilename { return .filename }
        if byTitle { return .title }
        if bySize { return .size }
        return nil
    }

    /// The file's folder from `root` ("" when it is right in it, the full folder when outside it).
    public static func relativeFolder(_ root: URL?, _ url: URL) -> String {
        let dir = url.deletingLastPathComponent().standardizedFileURL.path
        guard let root else { return dir }
        let base =
            root.standardizedFileURL.path.hasSuffix("/")
            ? String(root.standardizedFileURL.path.dropLast()) : root.standardizedFileURL.path
        if dir == base || dir == base + "/" { return "" }
        if dir.hasPrefix(base + "/") {
            let rest = String(dir.dropFirst(base.count + 1))
            return rest.hasSuffix("/") ? String(rest.dropLast()) : rest
        }
        return dir
    }

    /// A file name without its extension (".mp4"), as .NET's GetFileNameWithoutExtension.
    static func stemOf(_ name: String) -> String {
        let file = name.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? name
        guard let dot = file.lastIndex(of: ".") else { return file }
        return dot == file.startIndex ? "" : String(file[..<dot])
    }
}
