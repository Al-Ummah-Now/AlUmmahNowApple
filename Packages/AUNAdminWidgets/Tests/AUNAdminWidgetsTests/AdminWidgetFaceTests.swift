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
            figures: AdminSampleBoard.board(language, state: state, now: Self.now).figures, period: 30, preset: preset,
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

    @Test func overTheBudgetIsAnAlert() throws {
        let (usual, trouble) = (try faces(.en, .usual).face(.costs), try faces(.en, .trouble).face(.costs))
        #expect(!usual.isAlert)
        #expect(trouble.isAlert)
    }
}
