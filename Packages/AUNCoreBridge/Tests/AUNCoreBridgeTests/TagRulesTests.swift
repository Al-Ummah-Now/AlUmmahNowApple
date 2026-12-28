import Foundation
import Testing

@testable import AUNCoreBridge

/// The tag rules every app shares, case by case.
struct TagRulesTests {
    @Test(arguments: [
        ("#fiqh #salah, prayer", ["fiqh", "salah", "prayer"]),
        ("#Friday sermon #fiqh", ["Friday sermon", "fiqh"]),
        ("فقه، صلاة؛ #صلاة_الفجر", ["فقه", "صلاة", "صلاة الفجر"]),
        ("C#, ##x, #", ["C#", "x"]),
        ("Fiqh, fiqh", ["Fiqh"]),
        ("صَلاة, صلاة", ["صَلاة"]),
        ("صـــلاة, صلاة", ["صـــلاة"]),
        // Trimming, on both sides and inside.
        ("  fiqh  ", ["fiqh"]),
        ("Friday   sermon ", ["Friday sermon"]),
        ("\u{200F}#فقه\u{200E}\u{200B} , \u{00A0}hadith\u{FEFF}", ["فقه", "hadith"]),
        // Every separator, and a full-width hash.
        ("a,b،c;d؛e\tf\ng\r\nh", ["a", "b", "c", "d", "e", "f", "g", "h"]),
        ("＃one ＃two", ["one", "two"]),
        ("# spaced", ["spaced"]),
        ("snake_case, #snake_case_2", ["snake_case", "snake case 2"]),
        ("Friday sermon", ["Friday sermon"]),
        (" ,، ;\n", []),
        // The rest of the cases the website and the server test.
        ("صلاة, صـــلاة", ["صلاة"]),
        ("a_b, #a_c", ["a_b", "a c"]),
        ("#a_#b", ["a", "b"]),
        ("\u{200F}\u{202B}فقه\u{202C}, \u{FEFF}fiqh\u{200B}, \u{200F}#seerah", ["فقه", "fiqh", "seerah"]),
        ("\u{00A0}Friday\u{00A0}\u{00A0}sermon\u{00A0}", ["Friday sermon"]),
        ("أحمد, احمد", ["أحمد", "احمد"]),
        ("خانه\u{200C}ها, خانهها", ["خانه\u{200C}ها"]),
        (" ,، ;# ## ", []),
        (String(repeating: "a", count: 50), [String(repeating: "a", count: 50)]),
    ])
    func readsText(_ text: String, _ tags: [String]) {
        let result = TagRules.adding(TagRules.parse(text), to: [])
        #expect(result.tags == tags)
        #expect(result.left.isEmpty && result.problems.isEmpty)
    }

    @Test func aTagThatIsTooLongStaysAndTheOthersAreAdded() {
        let long = String(repeating: "a", count: 60)
        let result = TagRules.adding(TagRules.parse("fiqh, \(long), salah"), to: ["seerah"])
        #expect(result.tags == ["seerah", "fiqh", "salah"])
        #expect(result.added == ["fiqh", "salah"])
        #expect(result.left == [long])
        #expect(result.problems == [.tooLong])
    }

    /// The server counts UTF-16 units: an emoji is two.
    @Test func theLimitIsInUTF16Units() {
        #expect(!TagRules.isTooLong(String(repeating: "ا", count: 50)))
        #expect(TagRules.isTooLong(String(repeating: "ا", count: 51)))
        #expect(!TagRules.isTooLong(String(repeating: "🌙", count: 25)))
        #expect(TagRules.isTooLong(String(repeating: "🌙", count: 26)))
    }

    @Test func tagsBeyondThirtyStay() {
        let result = TagRules.adding((1...33).map { "t\($0)" }, to: [])
        #expect(result.tags.count == 30)
        #expect(result.left == ["t31", "t32", "t33"])
        #expect(result.problems == [.tooMany])
        // One that is there already is not one too many.
        #expect(TagRules.adding(["T1"], to: result.tags).problems.isEmpty)
    }

    @Test func aBoundaryIsASeparatorOrAHashAfterATag() {
        #expect(TagRules.boundaries(in: "Friday sermon") == 0)
        #expect(TagRules.boundaries(in: "#fiqh") == 0)
        #expect(TagRules.boundaries(in: "C#") == 0)
        #expect(TagRules.boundaries(in: "#fiqh #") == 1)
        #expect(TagRules.boundaries(in: "a, b") == 1)
    }

    @Test func aSuggestionMustBeOneTag() {
        #expect(TagRules.single(" fiqh ") == "fiqh")
        #expect(TagRules.single("a, b") == nil)
        #expect(TagRules.single("") == nil)
        #expect(TagRules.single(String(repeating: "a", count: 51)) == nil)
    }

    @Test func theFirstLetterDecidesTheDirection() {
        #expect(TagRules.isRightToLeft("«صلاة» Fajr"))
        #expect(!TagRules.isRightToLeft("2026 Ramadan رمضان"))
    }

    @Test func everyListIsTrimmed() {
        #expect(TagRules.cleaned(["  fiqh ", "", "FIQH", "Friday   sermon"]) == ["fiqh", "Friday sermon"])
    }
}
