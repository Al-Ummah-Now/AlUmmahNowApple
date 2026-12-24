import AUNCoreBridge
import AUNWidgetParts
import Foundation
import Testing

@testable import AUNAdminWidgets

struct AdminWidgetSnapshotTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func snapshot(_ parts: Set<AdminFigurePart> = [.attention], hoursOld: Double = 0) -> AdminWidgetSnapshot {
        var snapshot = AdminWidgetSnapshot(status: .signedIn, language: .en, themeID: "fawanees", frequency: .often)
        snapshot.readings[30] = .init(parts: parts, figures: AdminFigures(asOf: now - hoursOld * 3600, waiting: .ok([])))
        return snapshot
    }

    private func state(_ snapshot: AdminWidgetSnapshot, _ need: AdminWidgetNeed = .init(kind: .attention)) -> String {
        switch snapshot.state(need, now: now) {
        case .ready: "ready"
        case let other: other.key
        }
    }

    @Test func eachWidgetShowsItsOwnState() {
        #expect(state(snapshot()) == "ready")
        #expect(state(snapshot(), .init(kind: .jobs)) == "admin.widget.state.waiting", "placed since the last reading")
        #expect(state(snapshot(), .init(kind: .overview, preset: .minimal)) == "admin.widget.state.waiting")
        #expect(state(snapshot([.visits]), .init(kind: .visits, period: 7)) == "admin.widget.state.waiting")
        #expect(state(snapshot(hoursOld: 25)) == "admin.widget.state.expired")
        var failed = snapshot()
        failed.hasFailed = true
        #expect(state(failed) == "ready", "the numbers before the failure")
        #expect(state(failed, .init(kind: .jobs)) == "admin.widget.state.failed")
    }

    /// Whatever numbers are in the file, an account that may not see them shows none.
    @Test func noNumbersWithoutAnAccount() {
        for (status, key) in [
            (AdminWidgetSnapshot.Status.signedOut, "signedOut"), (.notStaff, "notStaff"), (.passkey, "passkey"),
        ] {
            var left = snapshot()
            left.status = status
            #expect(state(left) == "admin.widget.state.\(key)")
        }
    }

    @Test func itIsDrawnAgainWhenItsNumbersAreOldAndWhenTheyGo() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let need = AdminWidgetNeed(kind: .attention)
        let moments = AdminWidgetSnapshot.moments(need, snapshot(), now: now, calendar: calendar)
        #expect(moments.first == now)
        #expect(moments.contains(now + 3 * 3600 + 1))
        #expect(moments.last == now + 24 * 3600 + 1)
        #expect(moments.count == 4)
        #expect(AdminWidgetSnapshot.moments(need, nil, now: now) == [now])
        #expect(AdminWidgetSnapshot.moments(need, snapshot(hoursOld: 25), now: now) == [now])
    }

    @Test func whatIsSavedIsReadBack() throws {
        let store = AdminWidgetStore(folder: WidgetFolder(url: .temporaryDirectory.appending(path: UUID().uuidString)))
        defer { try? FileManager.default.removeItem(at: store.folder.url) }
        #expect(store.read() == nil)
        try store.folder.write(AdminWidgetSnapshot.sample(.ar, now: now))
        let saved = try #require(store.read())
        #expect(saved.language == .ar)
        #expect(Set(saved.readings.keys) == [7, 30, 90])
        let figures = try #require(saved.readings[30]?.figures)
        #expect(figures.visits.value?.visits == AdminSampleBoard.figures(.ar, now: now).visits.value?.visits)
        #expect(figures.site.value?.days.count == AdminSampleBoard.figures(.ar, now: now).site.value?.days.count)
        // Well under what a widget may hold.
        #expect(try Data(contentsOf: store.folder.url.appending(path: "snapshot.json")).count < 500_000)

        var newer = saved
        newer.version = 99
        try store.folder.write(newer)
        #expect(store.read() == nil, "a file of another version is no numbers")
    }

    @Test func everyWidgetKnowsWhatItAsksFor() {
        for kind in AdminWidgetKind.allCases { #expect(!AdminWidgetNeed(kind: kind).parts.isEmpty, "\(kind)") }
        for preset in AdminWidgetPreset.allCases {
            let need = AdminWidgetNeed(kind: .overview, preset: preset)
            #expect(preset.kinds.allSatisfy { AdminWidgetNeed(kind: $0).parts.isSubset(of: need.parts) }, "\(preset)")
        }
    }
}
