import AUNCoreBridge
import CoreText
import Foundation
import Observation
import SwiftUI

/// The viewer's caption font: the usual one, or the one that adds vowel marks to Arabic. One choice for every player,
/// kept on the device. The font's file is read only once it is chosen.
@MainActor @Observable
public final class CaptionFont {
    public static let shared = CaptionFont()

    /// The usual font until the viewer picks the other one.
    public var addsVowelMarks: Bool {
        didSet {
            guard addsVowelMarks != oldValue else { return }
            defaults.set(addsVowelMarks, forKey: Self.key)
            loadIfChosen()
        }
    }

    /// Nil until the font is ready; captions keep the usual one meanwhile.
    private(set) var face: CaptionFace?

    static let key = "AUNCaptionVowelMarks"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private(set) var loading: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        addsVowelMarks = defaults.bool(forKey: Self.key)
        loadIfChosen()
    }

    private func loadIfChosen() {
        guard addsVowelMarks, face == nil, loading == nil else { return }
        loading = Task { [weak self] in
            let face = await Task.detached(priority: .userInitiated) { CaptionFace.load() }.value
            self?.face = face
            self?.loading = nil
        }
    }
}

/// The font that adds vowel marks (Tashkeel Captions, SIL OFL 1.1, Resources/OFL-TashkeelCaptions.txt).
struct CaptionFace: @unchecked Sendable {
    // A Core Text descriptor never changes and may be used from any thread.
    let descriptor: CTFontDescriptor

    func font(size: CGFloat) -> CTFont { CTFontCreateWithFontDescriptor(descriptor, size, nil) }

    /// Reads the font and draws a first word off the main thread: the first use reads the font's rules and takes much
    /// longer than any line after it.
    static func load() -> CaptionFace? {
        guard let url = Bundle.module.url(forResource: "TashkeelCaptions", withExtension: "woff2"),
            let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData)
        else {
            AUNLog.player.error("The caption font with vowel marks could not be read")
            return nil
        }
        let face = CaptionFace(descriptor: descriptor)
        let word = NSAttributedString(
            string: "السلام", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): face.font(size: 16)])
        _ = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(word), nil, nil, nil)
        return face
    }
}

extension SubtitleCue {
    /// The cue's text, with `font` on the parts it may draw.
    func styled(_ text: String, vowelMarks font: CTFont?) -> AttributedString {
        guard let font, !vowelMarkRuns.isEmpty else { return AttributedString(text) }
        let scalars = Array(text.unicodeScalars)
        var result = AttributedString()
        func add(_ range: Range<Int>, marked: Bool) {
            guard !range.isEmpty, range.upperBound <= scalars.count else { return }
            var part = AttributedString(String(String.UnicodeScalarView(scalars[range])))
            if marked { part.font = Font(font) }
            result += part
        }
        var at = 0
        for run in vowelMarkRuns {
            add(at..<run.lowerBound, marked: false)
            add(run, marked: true)
            at = run.upperBound
        }
        add(at..<scalars.count, marked: false)
        return result
    }
}
