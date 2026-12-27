import CoreText
import Foundation
import SwiftUI
import Testing

@testable import AUNPlayer

private struct Vectors: Decodable {
    struct Track: Decodable, CustomTestStringConvertible {
        struct Cue: Decodable {
            let marked: String
            let credited: Bool?
        }
        let name: String
        let cues: [Cue]
        var testDescription: String { name }
    }
    let tracks: [Track]

    static let all: [Track] = {
        guard let url = Bundle.module.url(forResource: "caption-vowel-marks.vectors", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode(Vectors.self, from: data).tracks) ?? []
    }()
}

private func drawn(_ text: String, _ runs: [Range<Int>]) -> String {
    var scalars = Array(text.unicodeScalars)
    for run in runs.reversed() {
        scalars.insert("⟧", at: run.upperBound)
        scalars.insert("⟦", at: run.lowerBound)
    }
    return String(String.UnicodeScalarView(scalars))
}

/// Quran text never reaches the font that adds vowel marks. The lines are the website's.
@Suite struct CaptionVowelMarksTests {
    @Test func theLinesAreThere() { #expect(Vectors.all.count >= 20) }

    @Test(arguments: Vectors.all)
    fileprivate func marksOnlyWhatIsNotQuran(_ track: Vectors.Track) {
        let cues = track.cues.map {
            CaptionVowelMarks.Cue(
                text: $0.marked.filter { $0 != "⟦" && $0 != "⟧" }, credited: $0.credited ?? false)
        }
        let result = zip(cues, CaptionVowelMarks.runs(in: cues)).map { drawn($0.text, $1) }
        #expect(result == track.cues.map(\.marked))
    }

    @Test func onlyArabicTracks() {
        #expect(["ar", "ar-EG", "AR"].allSatisfy(CaptionVowelMarks.isArabic))
        #expect(!["en", "fa", "ur", "arc", ""].contains(where: CaptionVowelMarks.isArabic))
        let cue = SubtitleCue(start: 0, end: 1, text: "سلام")
        #expect(WebVTT.markVowelRuns([cue], language: "fa").first?.vowelMarkRuns == [])
        #expect(WebVTT.markVowelRuns([cue], language: "ar").first?.vowelMarkRuns == [0..<4])
    }

    /// The font adds marks as it draws, on this platform's own text engine, and the drawn verse has none of its glyphs.
    @Test func theFontAddsMarksAndTheVerseKeepsTheUsualFont() throws {
        let face = try #require(CaptionFace.load())
        let font = face.font(size: 40)
        func glyphs(_ text: String) -> [(String, Int)] {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            return (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run in
                let attributes = CTRunGetAttributes(run) as? [String: AnyObject]
                guard let used = attributes?[kCTFontAttributeName as String], CFGetTypeID(used) == CTFontGetTypeID() else {
                    return ("", 0)
                }
                return (CTFontCopyPostScriptName(unsafeDowncast(used, to: CTFont.self)) as String, CTRunGetGlyphCount(run))
            }
        }
        let plain = "السلام عليكم ورحمة الله"
        let shaped = glyphs(plain)
        #expect(shaped.allSatisfy { $0.0 == "TashkeelCaptions-Regular" }, "\(shaped)")
        #expect(shaped.reduce(0) { $0 + $1.1 } > plain.unicodeScalars.count, "more glyphs than letters: the added marks")

        let verse = "﴿قُلْ هُوَ ٱللَّهُ أَحَدٌ﴾ (الإخلاص ١)"
        let cue = try #require(
            WebVTT.markVowelRuns(
                [SubtitleCue(start: 0, end: 1, text: "قال الله تعالى: \(verse)\nالمصدر: مؤسسة القرآن")], language: "ar"
            ).first)
        let styled = cue.styled(cue.quranCaption.text, vowelMarks: font)
        #expect(String(styled.characters) == "قال الله تعالى: \(verse)", "the text itself never changes")
        let marked = styled.runs.filter { $0.font != nil }.map { String(styled[$0.range].characters) }
        #expect(marked == ["قال الله تعالى:"])
    }

    /// SwiftUI cuts what is drawn above a line's own height, and «الله» has the highest marks.
    @Test func theHighestMarksFitTheLine() throws {
        let font = try #require(CaptionFace.load()).font(size: 100)
        for text in ["قال الله تعالى", "بالله", "الحمد لله رب العالمين", "أولئك في الأرض"] {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            #expect(ink.maxY <= CTFontGetAscent(font) && -ink.minY <= CTFontGetDescent(font), "\(text): \(ink)")
        }
    }

    /// Long lines, as a slow Apple TV would draw them: the first word is the slow one and is drawn while loading.
    @Test func longLinesAreQuick() throws {
        let clock = ContinuousClock()
        var face: CaptionFace?
        let load = clock.measure { face = CaptionFace.load() }
        let font = try #require(face).font(size: 31)
        let line =
            "نتأمل اليوم معنى الصبر عند الشدة وكيف نشكر الله في كل حال ونسأله أن يعيننا على ذكره وشكره وحسن عبادته في الليل والنهار"
        let times = (0..<30).map { index in
            clock.measure {
                let text = NSAttributedString(
                    string: "\(line) \(index)", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                _ = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
            }
        }.sorted()
        Attachment.record("load \(load), median \(times[15]), slowest \(times[29])", named: "vowel-marks-speed.txt")
        #expect(times[15] < .milliseconds(50))
    }

    @MainActor @Test func theChoiceIsOffKeptAndReadsTheFontWhenChosen() async throws {
        let name = "vowel-marks-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = CaptionFont(defaults: defaults)
        #expect(!first.addsVowelMarks && first.loading == nil && first.face == nil)
        first.addsVowelMarks = true
        await first.loading?.value
        #expect(first.face != nil)
        let next = CaptionFont(defaults: defaults)
        #expect(next.addsVowelMarks)
        next.addsVowelMarks = false
        #expect(!CaptionFont(defaults: defaults).addsVowelMarks)
    }
}
