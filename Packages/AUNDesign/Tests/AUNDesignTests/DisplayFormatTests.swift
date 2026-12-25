import AUNCoreBridge
import Foundation
import Testing

@testable import AUNDesign

/// Owner decision 2026-11-15: Arabic shows Eastern Arabic (Hindi) numerals ٠–٩ everywhere, English keeps Arabic
/// numerals 0–9, whatever the device region or numbering settings.
@Suite struct DisplayFormatTests {
    static let asciiDigits = CharacterSet(charactersIn: "0123456789")
    static let date = Date(timeIntervalSince1970: 1_792_051_200)  // 2026-10-15 UTC

    @Test func publicationTimesShowJustNowForTheFirstMinuteAndClockSkew() {
        for offset in [-59.9, -0.9, 0, 30] {
            let timestamp = Self.date.addingTimeInterval(offset)
            #expect(DisplayFormat.published(timestamp, to: Self.date, .en) == "just now")
            #expect(DisplayFormat.published(timestamp, to: Self.date, .ar) == "الآن")
        }
        let earlier = Self.date.addingTimeInterval(-3600)
        #expect(DisplayFormat.published(earlier, to: Self.date, .en) == DisplayFormat.relative(earlier, to: Self.date, .en))
    }

    /// The views then the date; no views leaves the date alone, no date leaves it out, with no stray separator.
    @Test func viewerStatsNeverSayNoViews() {
        func stats(_ views: Int, days: Double?, published: Double? = nil, _ language: AppLanguage) -> String? {
            let date = { (days: Double?) in days.map { Self.date.addingTimeInterval(-$0 * 86_400) } }
            let video = Video(id: "v", title: "t", views: views, dateCreated: date(days), publishedAt: date(published))
            return DisplayFormat.viewerStats(video, now: Self.date, L10n(language)).map(Self.visible)
        }
        #expect(stats(1_200, days: 3, .en) == "1.2K views · 3 days ago")
        #expect(stats(1, days: 60, .en) == "1 view · 2 months ago" || stats(1, days: 60, .en) == "1 view · 1 month ago")
        #expect(stats(0, days: 3, .en) == "3 days ago")
        #expect(stats(1_200, days: nil, .en) == "1.2K views")
        #expect(stats(0, days: nil, .en) == nil)
        #expect(stats(0, days: 1, published: 3, .en) == "3 days ago", "The publish date comes first")
        let arabic = stats(1_200, days: 3, .ar) ?? ""
        #expect(arabic.contains("١٫٢ ألف مشاهدة، ") && arabic.contains("٣"), "\(arabic)")
        let arabicDate = stats(0, days: 3, .ar) ?? ""
        #expect(arabicDate.contains("٣") && !arabicDate.contains("مشاهد") && !arabicDate.contains("،"), "\(arabicDate)")
    }

    /// Every helper, in one language.
    static func samples(_ language: AppLanguage) -> [String] {
        [
            DisplayFormat.number(1_234_567, language),
            DisplayFormat.number(1.5, language),
            DisplayFormat.count(13_607, language),
            DisplayFormat.compact(6075, language),
            DisplayFormat.percent(0.256, language, fraction: 0...1),
            DisplayFormat.percent(0.12, language, signed: true),
            DisplayFormat.day(date, language),
            DisplayFormat.shortDay(date, language, now: date),
            DisplayFormat.dateTime(date, language),
            DisplayFormat.relative(date.addingTimeInterval(-3 * 3600), to: date, language),
            DisplayFormat.bytes(123_456_789, language),
            DisplayFormat.money(Decimal(string: "12.69")!, currency: "USD", language),
            DisplayFormat.duration(3661, language),
            DisplayFormat.timecode(milliseconds: 15_000, language),
            DisplayFormat.timecode(milliseconds: 3_725_400, language),
            DisplayFormat.days(28, L10n(language)),
            L10n(language)("player.skipForward", DisplayFormat.number(10, language)),
        ]
    }

    @Test(arguments: samples(.ar))
    func arabicHasNoArabicNumerals(_ text: String) {
        #expect(text.rangeOfCharacter(from: Self.asciiDigits) == nil, "\(text)")
        #expect(text.unicodeScalars.contains { (0x0660...0x0669).contains($0.value) }, "\(text)")
    }

    @Test func arabicMoneyUsesTheArabicCurrencyName() {
        let text = DisplayFormat.money(Decimal(string: "12.69")!, currency: "USD", .ar)
        #expect(!text.contains("US$") && !text.contains("$"))
        #expect(text.contains("١٢٫٦٩"))
    }

    @Test func englishIsUnchanged() {
        #expect(DisplayFormat.number(1_234_567, .en) == "1,234,567")
        #expect(DisplayFormat.percent(0.25, .en) == "25%")
        #expect(DisplayFormat.percent(0.12, .en, signed: true) == "+12%")
        #expect(DisplayFormat.money(Decimal(string: "12.69")!, currency: "USD", .en) == "$12.69")
        #expect(DisplayFormat.duration(3661, .en) == "1:01:01")
        #expect(DisplayFormat.timecode(milliseconds: 15_000, .en) == "0:15.0")
        for text in Self.samples(.en) { #expect(!text.unicodeScalars.contains { (0x0660...0x0669).contains($0.value) }) }
    }

    @Test func arabicExamples() {
        #expect(DisplayFormat.number(6075, .ar) == "٦٠٧٥")
        #expect(DisplayFormat.duration(75, .ar) == "١:١٥")
        #expect(DisplayFormat.timecode(milliseconds: 15_000, .ar) == "٠:١٥٫٠")
    }

    /// SF Arabic draws «٬» and «٫» alike, so the decimal mark must be the only one in Arabic text.
    @Test func arabicNumbersNeverCarryTheThousandsMark() {
        for text in Self.samples(.ar) { #expect(!text.contains("\u{066C}"), "\(text)") }
        #expect(DisplayFormat.number(20_325, .ar) == "٢٠٣٢٥")
        #expect(DisplayFormat.number(1_234.5, .ar, fraction: 1...1) == "١٢٣٤٫٥")
        #expect(DisplayFormat.count(128_800, .ar).contains("١٢٨٫٨"))
        #expect(DisplayFormat.number(20_325, .en) == "20,325")
    }

    @Test func pinnedLocaleIgnoresTheDeviceNumberingSystem() {
        #expect(AppLanguage.ar.locale.numberingSystem.identifier == "arab")
        #expect(AppLanguage.en.locale.numberingSystem.identifier == "latn")
    }

    @Test func inputDigitsAreNormalised() {
        #expect(DisplayFormat.normalizeDigits("١٢٣٤٥٦٧٨٩٠") == "1234567890")
        #expect(DisplayFormat.normalizeDigits("۱۲۳") == "123")
        #expect(DisplayFormat.normalizeDigits("abc 42 ٤٢") == "abc 42 42")
    }

    @Test func arabicViewsPutTheNumberFirstAndAgree() {
        // Foundation isolates `%@` arguments (FSI…PDI) and compact numbers use a no-break space; compare the visible text.
        func views(_ count: Int, _ l10n: L10n) -> String {
            DisplayFormat.views(count, l10n).replacingOccurrences(of: "\u{2068}", with: "")
                .replacingOccurrences(of: "\u{2069}", with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        let ar = L10n(.ar)
        #expect(views(1200, ar) == "١٫٢ ألف مشاهدة")
        #expect(views(0, ar) == "لا مشاهدات")
        #expect(views(1, ar) == "مشاهدة واحدة")
        #expect(views(2, ar) == "مشاهدتان")
        #expect(views(5, ar) == "٥ مشاهدات")
        #expect(views(40, ar) == "٤٠ مشاهدة")
        #expect(views(1, L10n(.en)) == "1 view")
        #expect(views(1200, L10n(.en)) == "1.2K views")
    }

    /// Owner rule 2026-11-20 (same on Android, Apple, Desktop, web): under 1,000 the noun agrees with the full count;
    /// from 1K the noun is the singular «مشاهدة» and the scale word agrees with the number shown (one decimal,
    /// truncated). Exactly 1 and 2 drop the digit; 2 before a noun is the construct «ألفا», never a digit + dual.
    static let viewCases: [(count: Int, ar: String, en: String)] = [
        (1, "مشاهدة واحدة", "1 view"),
        (2, "مشاهدتان", "2 views"),
        (3, "٣ مشاهدات", "3 views"),
        (8, "٨ مشاهدات", "8 views"),
        (10, "١٠ مشاهدات", "10 views"),
        (11, "١١ مشاهدة", "11 views"),
        (100, "١٠٠ مشاهدة", "100 views"),
        (1_000, "ألف مشاهدة", "1K views"),
        (1_300, "١٫٣ ألف مشاهدة", "1.3K views"),
        (1_310, "١٫٣ ألف مشاهدة", "1.3K views"),
        (2_000, "ألفا مشاهدة", "2K views"),
        (2_500, "٢٫٥ ألف مشاهدة", "2.5K views"),
        (3_000, "٣ آلاف مشاهدة", "3K views"),
        (8_000, "٨ آلاف مشاهدة", "8K views"),
        (8_020, "٨ آلاف مشاهدة", "8K views"),
        (11_000, "١١ ألف مشاهدة", "11K views"),
        (12_000, "١٢ ألف مشاهدة", "12K views"),
        (11_500, "١١٫٥ ألف مشاهدة", "11.5K views"),
        (100_000, "١٠٠ ألف مشاهدة", "100K views"),
        (120_000, "١٢٠ ألف مشاهدة", "120K views"),
        (1_000_000, "١ م مشاهدة", "1M views"),
        (1_200_000, "١٫٢ م مشاهدة", "1.2M views"),
        (2_000_000, "٢ م مشاهدة", "2M views"),
        (3_000_000, "٣ م مشاهدة", "3M views"),
        (15_000_000, "١٥ م مشاهدة", "15M views"),
        (2_000_000_000, "مليارا مشاهدة", "2B views"),
        (3_000_000_000, "٣ مليارات مشاهدة", "3B views"),
        (12_000_000_000, "١٢ مليار مشاهدة", "12B views"),
    ]

    static func visible(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    @Test func viewerMillionsUseArabicWords() {
        let arabic = L10n(.ar)
        #expect(Self.visible(DisplayFormat.viewerViews(1_200_000, arabic)) == "١٫٢ مليون مشاهدة")
        #expect(Self.visible(DisplayFormat.viewerViews(2_000_000, arabic)) == "مليونا مشاهدة")
        #expect(Self.visible(DisplayFormat.viewerViews(3_000_000, arabic)) == "٣ ملايين مشاهدة")
    }

    @Test(arguments: viewCases.indices)
    func viewCountsAgreeInBothLanguages(_ index: Int) {
        let item = Self.viewCases[index]
        #expect(Self.visible(DisplayFormat.views(item.count, L10n(.ar))) == item.ar)
        #expect(Self.visible(DisplayFormat.views(item.count, L10n(.en))) == item.en)
    }

    /// Compact numbers without a noun (tiles, chart ticks): the dual stands alone, and a whole number ending in 11–99
    /// takes the accusative («١٢ ألفًا»); 100 and decimals stay singular (owner rule 2026-11-21).
    static let tickCases: [(value: Double, ar: String, en: String)] = [
        (500, "٥٠٠", "500"),
        (1_000, "ألف", "1K"),
        (1_500, "١٫٥ ألف", "1.5K"),
        (2_000, "ألفان", "2K"),
        (3_000, "٣ آلاف", "3K"),
        (4_887, "٤٫٨ ألف", "4.8K"),
        (11_500, "١١٫٥ ألف", "11.5K"),
        (12_000, "١٢ ألفًا", "12K"),
        (100_000, "١٠٠ ألف", "100K"),
        (111_000, "١١١ ألفًا", "111K"),
        (120_000, "١٢٠ ألفًا", "120K"),
        (1_000_000, "١ م", "1M"),
        (1_200_000, "١٫٢ م", "1.2M"),
        (2_000_000, "٢ م", "2M"),
        (3_000_000, "٣ م", "3M"),
        (15_000_000, "١٥ م", "15M"),
        (12_000_000_000, "١٢ مليارًا", "12B"),
    ]

    @Test(arguments: tickCases.indices)
    func compactLabelsWithoutANoun(_ index: Int) {
        let item = Self.tickCases[index]
        #expect(Self.visible(DisplayFormat.compact(item.value, .ar)) == item.ar)
        #expect(Self.visible(DisplayFormat.compact(item.value, .en)) == item.en)
        #expect(Self.visible(DisplayFormat.count(Int(item.value), .ar)) == item.ar)
        #expect(Self.visible(DisplayFormat.count(Int(item.value), .en)) == item.en)
    }

    /// English and Arabic show the same number: truncated to one decimal, ".0" dropped (as on Android).
    static let truncationCases: [(value: Int, en: String, ar: String)] = [
        (1_299, "1.2K", "١٫٢ ألف"),
        (1_300, "1.3K", "١٫٣ ألف"),
        (33_600, "33.6K", "٣٣٫٦ ألف"),
        (20_600, "20.6K", "٢٠٫٦ ألف"),
        (999_999, "999.9K", "٩٩٩٫٩ ألف"),
        (1_250_000, "1.2M", "١٫٢ م"),
        (1_299_999, "1.2M", "١٫٢ م"),
        (15_000_000, "15M", "١٥ م"),
        (12_000, "12K", "١٢ ألفًا"),
        (999, "999", "٩٩٩"),
    ]

    @Test(arguments: truncationCases.indices)
    func compactCountsTruncateTheSameInBothLanguages(_ index: Int) {
        let item = Self.truncationCases[index]
        #expect(Self.visible(DisplayFormat.count(item.value, .en)) == item.en)
        #expect(Self.visible(DisplayFormat.count(item.value, .ar)) == item.ar)
        #expect(Self.visible(DisplayFormat.compact(Double(item.value), .en)) == item.en)
        #expect(Self.visible(DisplayFormat.views(item.value, L10n(.en))) == "\(item.en) views")
    }

    @Test func subscribersAgreeLikeViews() {
        let ar = L10n(.ar)
        #expect(Self.visible(DisplayFormat.subscribers(1, ar)) == "مشترك واحد")
        #expect(Self.visible(DisplayFormat.subscribers(5, ar)) == "٥ مشتركين")
        #expect(Self.visible(DisplayFormat.subscribers(2_000, ar)) == "ألفا مشترك")
        #expect(Self.visible(DisplayFormat.subscribers(2_000, L10n(.en))) == "2K subscribers")
        #expect(
            Self.visible(ar("studio.analytics.lifetime", DisplayFormat.views(2_000, ar), DisplayFormat.subscribers(3, ar), "٥٪"))
                == "منذ البداية: ألفا مشاهدة، ٣ مشتركين، تفاعل ٥٪")
    }

    @Test func arabicScaleWordAgreesWithTheShownNumber() {
        let ar: (Int) -> String = { Self.visible(DisplayFormat.count($0, .ar)) }
        #expect(ar(1_050) == "ألف")  // truncated to 1.0
        #expect(ar(1_990) == "١٫٩ ألف")  // truncated, not rounded to «ألفان»
        #expect(ar(2_050) == "ألفان")
        #expect(ar(10_050) == "١٠ آلاف")
        #expect(ar(10_999) == "١٠٫٩ ألف")
        #expect(ar(11_000) == "١١ ألفًا")
        #expect(ar(999_999) == "٩٩٩٫٩ ألف")
        #expect(ar(1_000_000) == "١ م")
        #expect(ar(1_990_000) == "١٫٩ م")  // truncated, never «٢ م»
        #expect(ar(2_500_000_000) == "٢٫٥ مليار")
        #expect(ar(2_000_000_000) == "ملياران")
        #expect(ar(7_000_000_000) == "٧ مليارات")
        #expect(ar(999) == "٩٩٩")
        #expect(DisplayFormat.count(8_020, .en) == "8K")
    }

    @Test func arabicSeparatorIsNotMistakenForZero() {
        let line = DisplayFormat.meta(["عام", "١٫٥ ألف مشاهدة", nil, ""], .ar)
        #expect(!line.contains("·"))
        #expect(!line.contains("•"))
        #expect(Self.visible(line) == "\u{200F}عام، ١٫٥ ألف مشاهدة")
        #expect(line.hasPrefix("\u{200F}"))
        #expect(
            DisplayFormat.meta(["Al Ummah Now", "1.2K views"], .en) == "\u{2068}Al Ummah Now\u{2069} · \u{2068}1.2K views\u{2069}"
        )
        let lifetime = L10n(.ar)("studio.analytics.lifetime", "١", "٢", "٣")
        #expect(!lifetime.contains("·") && !lifetime.contains("•"))
    }

    /// A video row's visibility, date and views: a separator between every two parts, the views included.
    @Test func rowDetailsSeparateEveryPart() {
        let arabic = DisplayFormat.meta(["عام", "١٢ نوفمبر", "٨ آلاف مشاهدة"], .ar)
        #expect(Self.visible(arabic) == "\u{200F}عام، ١٢ نوفمبر، ٨ آلاف مشاهدة")
        #expect(arabic.components(separatedBy: "، ").count == 3)
        let english = DisplayFormat.meta(["Public", "Nov 12", "8K views"], .en)
        #expect(Self.visible(english) == "Public · Nov 12 · 8K views")
    }

    /// Analytics ranges: 3–10 take the plural («٧ أيام»), 11–99 the accusative singular («٢٨ يومًا»), as with views.
    @Test func dayRangesTakeTheCountNounRules() {
        let ar = L10n(.ar)
        #expect(Self.visible(DisplayFormat.days(7, ar)) == "٧ أيام")
        #expect(Self.visible(DisplayFormat.days(3, ar)) == "٣ أيام")
        #expect(Self.visible(DisplayFormat.days(10, ar)) == "١٠ أيام")
        #expect(Self.visible(DisplayFormat.days(28, ar)) == "٢٨ يومًا")
        #expect(Self.visible(DisplayFormat.days(90, ar)) == "٩٠ يومًا")
        #expect(Self.visible(DisplayFormat.days(365, ar)) == "٣٦٥ يومًا")
        #expect(Self.visible(DisplayFormat.days(1, ar)) == "يوم واحد")
        #expect(Self.visible(DisplayFormat.days(2, ar)) == "يومان")
        #expect(Self.visible(DisplayFormat.days(7, L10n(.en))) == "7 days")
        #expect(Self.visible(DisplayFormat.days(1, L10n(.en))) == "1 day")
    }

    /// Arabic dates are Gregorian whatever the device's calendar, like English («١٢ نوفمبر», never «جمادى»).
    @Test func arabicDatesAreGregorian() throws {
        let date = try Date("2026-11-12T09:00:00Z", strategy: .iso8601)
        var islamic = Date.FormatStyle.dateTime.day().month().year()
        islamic.calendar = Calendar(identifier: .islamicUmmAlQura)
        islamic.timeZone = .gmt
        let text = Self.visible(DisplayFormat.date(date, islamic, .ar))
        #expect(text.contains("نوفمبر") && text.contains("٢٠٢٦"), "\(text)")
        #expect(DisplayFormat.shortDay(date, .ar, now: date).contains("نوفمبر"))
    }

    /// The web's `relativeTime` (apps/web/src/lib/notifications/render.ts): its cut-offs and strings.
    @Test func notificationTimeMatchesTheWeb() {
        let now = Self.date
        func ago(_ seconds: TimeInterval, _ language: AppLanguage) -> String {
            Self.visible(DisplayFormat.notificationTime(now.addingTimeInterval(-seconds), now: now, L10n(language)))
        }
        #expect(ago(59, .en) == "Just now")
        #expect(ago(60, .en) == "1 min ago")
        #expect(ago(5 * 60, .en) == "5 min ago")
        #expect(ago(59 * 60 + 59, .en) == "59 min ago")
        #expect(ago(3600, .en) == "1 h ago")
        #expect(ago(23 * 3600, .en) == "23 h ago")
        #expect(ago(86_400, .en) == "1 d ago")
        #expect(ago(29 * 86_400, .en) == "29 d ago")
        let month = now.addingTimeInterval(-30 * 86_400)
        let numeric = Date.FormatStyle.dateTime.day().month(.defaultDigits).year()
        #expect(ago(30 * 86_400, .en) == Self.visible(DisplayFormat.date(month, numeric, .en)))
        #expect(ago(30 * 86_400, .en).contains("/2026"))
        #expect(ago(30, .ar) == "الآن")
        #expect(ago(60, .ar) == "منذ دقيقة")
        #expect(ago(2 * 60, .ar) == "منذ دقيقتين")
        #expect(ago(5 * 60, .ar) == "منذ ٥ دقائق")
        #expect(ago(11 * 60, .ar) == "منذ ١١ دقيقة")
        #expect(ago(2 * 3600, .ar) == "منذ ساعتين")
        #expect(ago(3 * 86_400, .ar) == "منذ ٣ أيام")
        #expect(ago(11 * 86_400, .ar) == "منذ ١١ يومًا")
        #expect(ago(30 * 86_400, .ar) == Self.visible(DisplayFormat.date(month, numeric, .ar)))
        #expect(ago(30 * 86_400, .ar).contains("٢٠٢٦"))
    }

    /// Deleting and editing several videos: never "1 video(s)" or «١ من المرئيات».
    @Test func videoActionsNameTheirCountInWords() {
        let said: (Int, String, AppLanguage) -> String = { Self.visible(DisplayFormat.counted($0, $1, L10n($2))) }
        let delete = "studio.content.deleteTitle"
        #expect(said(1, delete, .en) == "Delete 1 video?")
        #expect(said(3, delete, .en) == "Delete 3 videos?")
        #expect(said(1, delete, .ar) == "حذف مرئي واحد؟")
        #expect(said(2, delete, .ar) == "حذف مرئيين؟")
        #expect(said(3, delete, .ar) == "حذف ٣ مرئيات؟")
        #expect(said(11, delete, .ar) == "حذف ١١ مرئيًا؟")
        #expect(said(100, delete, .ar) == "حذف ١٠٠ مرئي؟")
        #expect(said(1, "studio.deleted.purgeTitle", .en) == "Delete 1 video permanently?")
        #expect(said(2, "studio.deleted.purgeTitle", .ar) == "حذف مرئيين نهائيًا؟")
        #expect(said(1, "studio.deleted.purgeMessage", .en).hasPrefix("It is erased"))
        #expect(said(2, "studio.deleted.purgeMessage", .en).hasPrefix("They are erased"))
        #expect(said(1, "studio.bulk.footer", .en).hasPrefix("Applies to 1 selected video."))
        #expect(said(3, "studio.bulk.footer", .ar).hasPrefix("يُطبَّق على ٣ مرئيات محددة."))
        #expect(said(1, "studio.editor.clips", .en) == "1 clip")
        #expect(said(1, "studio.captions.cues", .en) == "1 caption")
    }

    /// No text guesses at a plural with "(s)".
    @Test func noTextHedgesItsPlural() {
        for language in AppLanguage.allCases {
            let l10n = L10n(language)
            for key in l10n.allKeys { #expect(!l10n(key).contains("(s)"), "\(key)") }
        }
    }

    /// Sentences whose noun follows a count agree with it at every CLDR category (owner 2026-12-20,
    /// «أطول من ١٠٠ حرفًا»): 1 and 2 are words, 3–10 plural, 11–99 accusative singular, 100+ genitive singular.
    @Test func countedSentencesAgreeWithTheirNumber() {
        let ar = L10n(.ar)
        let interval: (Int) -> String = { Self.visible(DisplayFormat.counted($0, "studio.upload.interval", ar)) }
        #expect(interval(1) == "ثم مرئي كل ساعة")
        #expect(interval(2) == "ثم مرئي كل ساعتين")
        #expect(interval(3) == "ثم مرئي كل ٣ ساعات")
        #expect(interval(10) == "ثم مرئي كل ١٠ ساعات")
        #expect(interval(11) == "ثم مرئي كل ١١ ساعة")
        #expect(interval(99) == "ثم مرئي كل ٩٩ ساعة")
        #expect(interval(100) == "ثم مرئي كل ١٠٠ ساعة")
        #expect(interval(101) == "ثم مرئي كل ١٠١ ساعة")
        let starts: (Int) -> String = { Self.visible(DisplayFormat.counted($0, "studio.analytics.retentionStarts", ar)) }
        #expect(starts(1) == "بناءً على مشاهدة واحدة بدأت في هذه المدة.")
        #expect(starts(2) == "بناءً على مشاهدتين بدأتا في هذه المدة.")
        #expect(starts(3) == "بناءً على ٣ مشاهدات بدأت في هذه المدة.")
        #expect(starts(11) == "بناءً على ١١ مشاهدة بدأت في هذه المدة.")
        #expect(starts(1_000) == "بناءً على ألف مشاهدة بدأت في هذه المدة.")
        #expect(
            Self.visible(DisplayFormat.counted(1, "studio.analytics.retentionStarts", L10n(.en)))
                == "Based on 1 view that started in this period.")
        #expect(Self.visible(DisplayFormat.counted(5, "admin.sla.left", ar)) == "بقي ٥ دقائق")
        #expect(Self.visible(DisplayFormat.counted(2, "admin.offline.updated", ar)) == "غير متصل، آخر تحديث قبل دقيقتين")
        let details: (Int) -> String = {
            Self.visible(
                ar("studio.error.held.detailsLength.\(DisplayFormat.pluralCategory($0, .ar))", DisplayFormat.number($0, .ar)))
        }
        #expect(details(1) == "أدخل حرفًا واحدًا أو أقل.")
        #expect(details(10) == "أدخل ١٠ أحرف أو أقل.")
        #expect(details(99) == "أدخل ٩٩ حرفًا أو أقل.")
        #expect(!details(5_000).contains("حرفًا"))
        let files: (Int) -> String = {
            Self.visible(
                ar(
                    "studio.assets.usage.\(DisplayFormat.pluralCategory($0, .ar))", "١ م.ب", "٢ م.ب", "٣",
                    DisplayFormat.number($0, .ar)))
        }
        #expect(files(2).hasSuffix("٣ من ملفين"))
        #expect(files(10).hasSuffix("٣ من ١٠ ملفات"))
        #expect(files(50).hasSuffix("٣ من ٥٠ ملفًا"))
        #expect(files(500).hasSuffix("٣ من ٥٠٠ ملف"))
    }

    @Test func weekdaysAndCountries() {
        #expect((1...7).map { DisplayFormat.weekday($0, .en) } == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
        #expect(DisplayFormat.weekday(1, .ar) == "أحد")
        #expect(DisplayFormat.country("EG", .en) == "Egypt")
        #expect(DisplayFormat.country("EG", .ar) == "مصر")
    }

    /// A menu takes a row's direction from its first letter, and a speech model's name is Latin.
    @Test(arguments: ["studio.captions.onDevice.installed", "studio.captions.onDevice.notInstalled"])
    func aModelsNameLeavesItsArabicRowRightToLeft(_ key: String) {
        #expect(L10n(.ar)(key, "large-v3", "٣ غيغابايت").hasPrefix("\u{200F}large-v3"))
        #expect(L10n(.en)(key, "large-v3", "3 GB").hasPrefix("large-v3"))
    }
}
