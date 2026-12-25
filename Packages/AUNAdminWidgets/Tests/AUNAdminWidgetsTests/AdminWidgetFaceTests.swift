import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdminWidgets
@testable import AUNWidgetParts

struct AdminWidgetFaceTests {
    static let now = Date(timeIntervalSince1970: 1_798_105_305)

    func faces(
        _ language: AppLanguage = .en, _ state: AdminSampleBoard.State = .usual, preset: AdminWidgetPreset = .all
    ) -> AdminWidgetFaces {
        AdminWidgetFaces(
            figures: AdminSampleBoard.figures(language, state: state, now: Self.now), period: 30, preset: preset,
            l10n: L10n(language))
    }

    /// A missing text would show its key.
    @Test(arguments: AppLanguage.allCases, AdminSampleBoard.State.allCases)
    func everyFaceIsInWords(_ language: AppLanguage, _ state: AdminSampleBoard.State) throws {
        let l10n = L10n(language)
        for kind in AdminWidgetKind.allCases {
            let face = try faces(language, state).face(kind)
            var texts = [
                face.headline, face.caption, face.aside, face.rowsTitle, l10n(kind.titleKey), l10n("\(kind.titleKey).about"),
            ]
            texts += face.stats.flatMap { [$0.name, $0.value] }
            texts += face.rows.flatMap { [$0.name, $0.value, $0.detail] }
            for text in texts.compactMap(\.self) { #expect(!text.contains("admin."), "\(kind) \(text)") }
        }
        for preset in AdminWidgetPreset.allCases { #expect(!l10n(preset.titleKey).contains("admin.")) }
        let states: [AdminWidgetState] = [.waiting, .signedOut, .notStaff, .passkey, .failed, .expired]
        for state in states { #expect(!l10n(state.key).contains("admin.")) }
        for gap in [AdminWidgetGap.forbidden, .unavailable] { #expect(!l10n(gap.key).contains("admin.")) }
    }

    @Test func theLockScreenNeverShowsMoney() {
        for kind in [AdminWidgetKind.costs, .cloud, .overview] { #expect(kind.sizes.filter(\.isAccessory).isEmpty) }
    }

    /// Where there is no room for a bar a day, a bad day still shows.
    @Test func narrowUptimeBarsKeepTheWorstDay() {
        var days = [Double?](repeating: 1, count: 90)
        days[89] = nil
        days[40] = 0.5
        #expect(UptimeBars.bars(days, most: 90) == days)
        let bars = UptimeBars.bars(days, most: 40)
        #expect(bars.count == 30)
        #expect(bars.filter { $0 == 0.5 }.count == 1)
        #expect(UptimeBars.bars([1, 1, nil, nil], most: 2) == [1, nil])
    }

    @Test func whatIsLateComesFirstAndOpensItsOwnPage() throws {
        let face = try faces().face(.attention)
        #expect(face.isAlert)
        #expect(face.rows.first?.id == "reports")
        #expect(face.rows.first?.path == "decisions/reports")
        #expect(face.rows.first { $0.id == "signals" }?.path == "decisions/text")
    }

    @Test func aForbiddenSectionHasNoFace() {
        let none = AdminFigures(
            asOf: Self.now, waiting: .forbidden, users: .forbidden, visits: .forbidden, views: .forbidden, costs: .forbidden,
            playback: .forbidden, newsletter: .forbidden, content: .forbidden, site: .forbidden, live: .forbidden,
            jobs: .unavailable)
        let faces = AdminWidgetFaces(figures: none, period: 30, preset: .all, l10n: L10n(.en))
        #expect(throws: AdminWidgetGap.forbidden) { try faces.face(.costs) }
        #expect(throws: AdminWidgetGap.unavailable) { try faces.face(.jobs) }
        // The overview leaves out what may not be seen instead of failing.
        let overview = try? faces.face(.overview)
        #expect(overview?.rows.isEmpty == true)
    }

    @Test func thePresetsAreTheirNumbers() throws {
        let minimal = try faces(preset: .minimal).face(.overview)
        #expect(minimal.rows.map(\.id) == ["attention", "health"])
        let costs = try faces(preset: .costs).face(.overview)
        #expect(costs.rows.map(\.id) == ["costs", "cloud"])
    }

    /// However many parts are down and whatever they are called, the line's own name fits beside its value.
    @Test func theOverviewCountsThePartsAndNamesTheBrokenOneInItsDetail() throws {
        let row = try #require(try faces(.en, .trouble).face(.overview).rows.first { $0.id == "health" })
        #expect(row.value == "13 of 15")
        #expect(row.detail == "Live streams")
        #expect(row.isAlert)
    }

    /// "4 running" in red reads as four failures.
    @Test(arguments: [(AppLanguage.en, "2 failed", "4 running"), (.ar, "فشلت \u{2068}٢\u{2069}", "تعمل \u{2068}٤\u{2069}")])
    func onlyTheFailedJobsAreRed(_ language: AppLanguage, _ failed: String, _ running: String) throws {
        let jobs = try faces(language).face(.jobs)
        #expect(jobs.isAlert && jobs.hasPlainHeadline)
        #expect(jobs.aside == failed)
        let bad = jobs.rows.filter { $0.isAlert }
        #expect(bad.count == 2)
        #expect(bad.filter { $0.hasPlainValue }.count == 2)
        let row = try #require(try faces(language, preset: .critical).face(.overview).rows.first { $0.id == "jobs" })
        #expect(row.value == failed && row.isAlert && !row.hasPlainValue)
        #expect(row.detail == running && row.hasPlainDetail)
        let quiet = try #require(try faces(language, .quiet).face(.overview).rows.first { $0.id == "jobs" })
        #expect(!quiet.isAlert && quiet.detail == nil)
    }

    /// Twenty that wait are not twenty that are late.
    @Test func onlyWhatIsLateIsRed() throws {
        let face = try faces().face(.attention)
        #expect(face.headline == "20" && face.hasPlainHeadline)
        #expect(face.aside == "1 overdue")
        #expect(face.rows.first?.hasPlainValue == true)
        let row = try #require(try faces().face(.overview).rows.first)
        #expect(row.value == "1 overdue" && row.isAlert && !row.hasPlainValue)
        #expect(row.detail == "20 waiting" && row.hasPlainDetail)
        // Where that does not fit: the total with the sign, and the full words for a screen reader.
        let brief = row.briefly
        #expect(brief.value == "20" && brief.isAlert && brief.hasPlainValue)
        #expect(brief.spoken == ["Needs attention", "1 overdue", "20 waiting"])
    }

    /// The fifth of the eight has failures: where only four fit, it takes the place of one that is well.
    @Test func whatNeedsAttentionIsNeverLeftOut() throws {
        let face = try faces().face(.overview)
        #expect(face.rows.count == 8)
        #expect(face.rows(most: 4).map(\.id) == ["attention", "health", "costs", "jobs"])
        #expect(face.rows(most: 8).map(\.id) == face.rows.map(\.id))
    }

    /// Beside a long title only the day is said; a screen reader still has the time.
    @Test func aStreamOfAnotherDayLeavesItsTitleRoom() throws {
        let rows = try faces().face(.live).rows
        let later = try #require(rows.last)
        let day = try #require(later.brief)
        #expect(later.isTitle && later.value.contains(day) && later.value != day)
        #expect(later.spoken.contains(later.value))
        #expect(rows.dropLast().allSatisfy { $0.brief == nil })
    }

    @Test func overTheBudgetIsAnAlert() throws {
        let (usual, trouble) = (try faces(.en, .usual).face(.costs), try faces(.en, .trouble).face(.costs))
        #expect(!usual.isAlert)
        #expect(trouble.isAlert)
    }
}
