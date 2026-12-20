import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

func reuploadVideo(
    _ title: String, original: String? = nil, size: Int64? = nil, localized: LocalizedText? = nil,
    status: StudioStatus = .failed, kind: String? = "upload", recovery: String? = "upload_again"
) -> StudioVideo {
    StudioVideo(
        id: "v1", title: title, titleLocalized: localized, description: "About it", isPublic: false,
        tags: ["a", " ", "b "], uploadStatus: "failed", studioStatus: status, failureKind: kind,
        originalFilename: original, fileSize: size, failureRecovery: recovery)
}

private func f(_ path: String, _ size: Int64 = 100) -> (url: URL, size: Int64) { (URL(filePath: path), size) }

private func names(_ hits: [ReuploadFileHit]) -> [String] { hits.map(\.url.lastPathComponent) }

/// The re-upload matcher, on the same cases as Desktop's ReuploadFileSearchTests (AlUmmahNowDesktop#200) and Android's
/// ReuploadMatcherTest, so a file is judged the same on every platform; then the after-pick check mobile adds.
@Suite(.timeLimit(.minutes(2)))
struct ReuploadMatcherTests {
    @Test func looksForTheOriginalFileNameElseTheTitle() {
        let named = ReuploadMatcher.lookFor(reuploadVideo("Seerah 11", original: " seerah-ep11 final.MP4 "), language: .en)
        #expect(named.text == "seerah-ep11 final.MP4")
        #expect(named.isFileName)
        #expect(
            ReuploadMatcher.initialQuery(reuploadVideo("Seerah 11", original: "seerah-ep11 final.MP4"), language: .en)
                == "seerah-ep11 final")
        #expect(ReuploadMatcher.lookFor(reuploadVideo("Seerah 11"), language: .en) == ("Seerah 11", false))
        #expect(ReuploadMatcher.lookFor(reuploadVideo("Seerah 11", original: "   "), language: .en) == ("Seerah 11", false))
        let both = reuploadVideo("Seerah 11", localized: LocalizedText(en: "Seerah 11", ar: "السيرة ١١"))
        #expect(ReuploadMatcher.lookFor(both, language: .ar).text == "السيرة ١١")
        #expect(ReuploadMatcher.initialQuery(both, language: .ar) == "السيرة ١١")
    }

    @Test(arguments: [
        ("إيمان", "ايمان"), ("آيات القرآن", "ايات القران"), ("خطبة الجمعة", "خطبه الجمعه"), ("فتاوى", "فتاوي"),
        ("مسؤول", "مسوول"), ("ٱلرَّحْمَٰن", "الرحمن"), ("الحلقة ١٢", "الحلقه 12"), ("Part_۳", "part 3"),
    ])
    func foldsTheLettersWrittenEitherWay(text: String, expected: String) {
        #expect(ReuploadMatcher.key(text) == expected)
    }

    @Test func findsArabicNamesWrittenAnotherWay() {
        let hits = ReuploadMatcher.rank(
            [f("/v/خطبه الجمعه الحلقه 3.mp4"), f("/v/other.mp4")], video: reuploadVideo("x"), query: "خُطْبَة الجُمُعَة الحلقة ٣")
        #expect(names(hits) == ["خطبه الجمعه الحلقه 3.mp4"])
    }

    @Test func theSameFileNameComesFirstThenTheTitleThenTheMostWords() {
        let v = reuploadVideo("Seerah the Makkan years episode 11", original: "seerah-ep11.mp4")
        let files = [
            f("/v/seerah episode 2.mp4"), f("/v/Seerah the Makkan years episode 11.mov"), f("/v/seerah_ep11.mp4"),
            f("/v/seerah the makkan years.mp4"), f("/v/holiday.mp4"),
        ]
        let hits = ReuploadMatcher.rank(files, video: v, query: "seerah episode 11")
        // One searched word of three is too few: "seerah the makkan years" and "holiday" are left out
        #expect(names(hits) == ["seerah_ep11.mp4", "Seerah the Makkan years episode 11.mov", "seerah episode 2.mp4"])
        #expect(hits[0].reason == .filename)
        #expect(hits[1].reason == .title)
        #expect(hits[2].reason == nil)
    }

    @Test func theSizeTheServerKeptRaisesAFileAndKeepsItListed() {
        let files = [f("/v/khutbah a.mp4", 10), f("/v/VID_0042.mp4", 5000), f("/v/khutbah b.mp4", 20)]
        let hits = ReuploadMatcher.rank(files, video: reuploadVideo("Friday khutbah", size: 5000), query: "khutbah")
        #expect(names(hits).first == "VID_0042.mp4")
        #expect(hits[0].reason == .size)
        #expect(hits.count == 3)
    }

    @Test func nameAndSizeTogetherIsTheStrongest() {
        let v = reuploadVideo("Friday khutbah", original: "khutbah.mp4", size: 5000)
        let hits = ReuploadMatcher.rank([f("/v/other.mp4", 5000), f("/v/khutbah.mp4", 5000)], video: v, query: "")
        #expect(names(hits).first == "khutbah.mp4")
        #expect(hits[0].reason == .nameAndSize)
    }

    @Test func anEmptySearchListsEveryFileInNaturalOrder() {
        let hits = ReuploadMatcher.rank(
            [f("/v/part 10.mp4"), f("/v/part 2.mp4"), f("/v/part 1.mp4")], video: reuploadVideo("x"), query: "  ")
        #expect(names(hits) == ["part 1.mp4", "part 2.mp4", "part 10.mp4"])
    }

    @Test func leavesOutFilesWithTooFewOfTheWords() {
        #expect(
            names(ReuploadMatcher.rank([f("/v/kahf.mp4"), f("/v/seerah.mp4")], video: reuploadVideo("x"), query: "Kahf")) == [
                "kahf.mp4"
            ])
        #expect(ReuploadMatcher.rank([f("/v/kahf.mp4")], video: reuploadVideo("x"), query: "nothing like it").isEmpty)
    }

    @Test func aFolderNameCountsForLess() {
        let hits = ReuploadMatcher.rank(
            [f("/v/kahf/part 1.mp4"), f("/v/kahf part 1.mp4")], video: reuploadVideo("x"), query: "kahf part 1",
            root: URL(filePath: "/v"))
        #expect(names(hits) == ["kahf part 1.mp4", "part 1.mp4"])
        #expect(hits[0].folder == "")
        #expect(hits[1].folder == "kahf")
    }

    @Test func arabicDigitsMatchLatinDigits() {
        let hits = ReuploadMatcher.rank(
            [f("/v/الحلقة 11.mp4"), f("/v/الحلقة 12.mp4")], video: reuploadVideo("x"), query: "الحلقة ١١")
        #expect(names(hits).first == "الحلقة 11.mp4")
    }

    @Test func theTitleMatchesArabicNamesWrittenAnotherWay() {
        let check = ReuploadMatcher.check(reuploadVideo("خطبة الجمعة: الصبر"), name: "خطبه الجمعه الصبر.mp4", size: 100)
        #expect(check.reason == .title)
        #expect(!check.warn)
    }

    // MARK: After a pick

    @Test func theSameNameAndSizeIsNotWarnedAbout() {
        let check = ReuploadMatcher.check(
            reuploadVideo("Friday khutbah", original: "Khutbah 12.MP4", size: 5000), name: "khutbah_12.mp4", size: 5000)
        #expect(check.reason == .nameAndSize)
        #expect(!check.warn)
    }

    @Test func aRenamedFileOfTheKeptSizeIsNotWarnedAbout() {
        // Photos gives its own names: the size vouches for it
        let check = ReuploadMatcher.check(
            reuploadVideo("Friday khutbah", original: "khutbah.mp4", size: 5000), name: "IMG_4021.MOV", size: 5000)
        #expect(check.reason == .size)
        #expect(!check.warn)
    }

    @Test func anotherSizeIsWarnedAboutEvenWithTheSameName() {
        let check = ReuploadMatcher.check(
            reuploadVideo("Friday khutbah", original: "khutbah.mp4", size: 5000), name: "khutbah.mp4", size: 4000)
        #expect(check.reason == .filename)
        #expect(check.sizeDiffers)
        #expect(check.warn)
    }

    @Test func anotherNameWithNoKeptSizeIsWarnedAbout() {
        let check = ReuploadMatcher.check(
            reuploadVideo("Friday khutbah", original: "khutbah.mp4"), name: "holiday.mp4", size: 4000)
        #expect(check.reason == nil)
        #expect(check.nameDiffers)
        #expect(!check.sizeDiffers)
        #expect(check.warn)
    }

    @Test func theTitleInAnyLanguageIsAName() {
        let v = reuploadVideo("Friday khutbah", localized: LocalizedText(ar: "خطبة الجمعة"))
        #expect(!ReuploadMatcher.check(v, name: "خطبه الجمعه.mov", size: 1).warn)
    }

    @Test func onlyAFailedUploadNeedsUploadingAgain() {
        #expect(reuploadVideo("x").needsUploadAgain)
        #expect(!reuploadVideo("x", recovery: "process_again").needsUploadAgain)
        #expect(!reuploadVideo("x", kind: "publish").needsUploadAgain)
        #expect(!reuploadVideo("x", status: .published).needsUploadAgain)
    }

    /// The sizes the warning compares, as the creator reads them: Arabic digits, and a decimal point that is U+066B
    /// «٫» (SF Arabic draws it like a comma, so only its code point tells).
    @Test func sizesReadAsTheCreatorWritesThem() {
        #expect(DisplayFormat.fileSize(512_000_000, .ar) == "٥١٢ ميغابايت")
        #expect(DisplayFormat.fileSize(734_003_200, .ar) == "٧٣٤ ميغابايت")
        #expect(DisplayFormat.fileSize(512_000_000, .en) == "512 MB")
        let decimal = DisplayFormat.fileSize(1_400_000_000, .ar)
        #expect(decimal == "١٫٤ غيغابايت")
        #expect(decimal.unicodeScalars.contains("\u{066B}"))
        #expect(!decimal.unicodeScalars.contains(","))
        #expect(!decimal.unicodeScalars.contains("\u{060C}"))
    }

    @Test func readsTheFieldsTheServerKept() throws {
        let json = """
            {"id":"v9","title":"T","originalFilename":"a.mp4","fileSize":42,"failureKind":"upload",
             "processingFailure":{"recovery":"upload_again"},"studioStatus":"failed"}
            """
        let v = try JSONDecoder().decode(StudioVideo.self, from: Data(json.utf8))
        #expect(v.originalFilename == "a.mp4")
        #expect(v.fileSize == 42)
        #expect(v.failureRecovery == "upload_again")
    }
}
