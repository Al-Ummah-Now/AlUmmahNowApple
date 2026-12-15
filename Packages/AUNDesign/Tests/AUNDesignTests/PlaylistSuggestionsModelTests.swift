import AUNCoreBridge
import Foundation
import Testing

@testable import AUNDesign

@MainActor
struct PlaylistSuggestionsModelTests {
    private func model(_ service: FixturePlaylistSuggestions = FixturePlaylistSuggestions()) -> PlaylistSuggestionsModel {
        PlaylistSuggestionsModel(service: service, channelID: "fixture-channel")
    }

    @Test func listsOpenSuggestionsAndTheSetAsideOnes() async {
        let model = model()
        await model.load()
        #expect(model.items.map(\.id) == ["fiqh", "prophets", "ramadan", "adhkar"])
        #expect(model.lastScannedAt != nil)
        await model.load(status: .dismissed)
        #expect(model.items.map(\.id) == ["khutbah"])
    }

    @Test func reviewTicksEveryMemberAndPrefillsBothNames() async throws {
        let model = model()
        await model.load()
        await model.review(try #require(model.items.first))
        let draft = try #require(model.draft)
        #expect(draft.ticked.count == 12)
        #expect(draft.titleEN == "Fiqh of Purification")
        #expect(draft.titleAR == "فقه الطهارة")
        #expect(draft.visibility == .public)
        // A second press hides the review.
        await model.review(try #require(model.items.first))
        #expect(model.draft == nil)
    }

    @Test func arabicOnlyTitleFillsTheArabicName() async throws {
        let model = model()
        await model.load()
        await model.review(try #require(model.items.first { $0.id == "adhkar" }))
        let draft = try #require(model.draft)
        #expect(draft.titleEN.isEmpty)
        #expect(draft.titleAR == "أذكار الصباح والمساء")
    }

    @Test func createSendsTickedVideosInSeriesOrderAndLeavesTheList() async throws {
        let service = FixturePlaylistSuggestions()
        let model = model(service)
        await model.load()
        await model.review(try #require(model.items.first))
        let members = try #require(model.draft?.suggestion.members)
        model.toggle(members[1])
        model.draft?.visibility = .unlisted
        await model.create()
        let created = try #require(model.created)
        #expect(created.title == LocalizedText(en: "Fiqh of Purification", ar: "فقه الطهارة"))
        #expect(!model.items.contains { $0.id == "fiqh" })
        #expect(model.draft == nil)
        #expect(await service.createdPlaylists.count == 1)
        // Accepted: a reload no longer lists it.
        await model.load()
        #expect(!model.items.contains { $0.id == "fiqh" })
    }

    @Test func createNeedsANameAndATick() async throws {
        let model = model()
        await model.load()
        await model.review(try #require(model.items.first))
        model.draft?.titleEN = "  "
        model.draft?.titleAR = ""
        await model.create()
        #expect(model.draft?.problem == "nameRequired")
        model.draft?.titleAR = "فقه الطهارة"
        model.toggleAll()
        #expect(model.draft?.ticked.isEmpty == true)
        await model.create()
        #expect(model.draft?.problem == "noneTicked")
        model.toggleAll()
        #expect(model.draft?.allTicked == true)
        await model.create()
        #expect(model.created != nil)
    }

    @Test func notNowAndShowAgainMoveASuggestionBetweenTheLists() async throws {
        let model = model()
        await model.load()
        await model.dismiss(try #require(model.items.first { $0.id == "ramadan" }))
        #expect(!model.items.contains { $0.id == "ramadan" })
        await model.load(status: .dismissed)
        #expect(Set(model.items.map(\.id)) == ["ramadan", "khutbah"])
        await model.restore(try #require(model.items.first { $0.id == "ramadan" }))
        await model.load(status: .open)
        #expect(model.items.contains { $0.id == "ramadan" })
    }

    @Test func staleRevisionReloadsTheList() async throws {
        let service = FixturePlaylistSuggestions()
        let model = model(service)
        await model.load()
        let stale = try #require(model.items.first)
        try await service.dismiss(id: stale.id, channelID: "c", revision: stale.revision, key: UUID())
        try await service.restore(id: stale.id, channelID: "c", key: UUID())
        await model.dismiss(stale)
        #expect(model.errorCode == "stale_revision")
        #expect(model.items.contains { $0.id == stale.id && $0.revision != stale.revision })
    }

    @Test func failedLoadAndFailedScanAreReported() async {
        let failing = model(FixturePlaylistSuggestions(mode: .loadFailure))
        await failing.load()
        #expect(failing.errorCode == "service_unavailable")
        #expect(failing.items.isEmpty)

        let scanning = model(FixturePlaylistSuggestions(mode: .scanFailure))
        await scanning.load()
        await scanning.scan()
        #expect(scanning.isScanning)
        await scanning.observeJob()
        #expect(scanning.scanFailed)
    }

    @Test func succeededScanReloads() async {
        let model = model(FixturePlaylistSuggestions(mode: .normal))
        await model.load()
        await model.scan()
        await model.observeJob()
        #expect(model.job == nil)
        #expect(!model.items.isEmpty)
    }

    @Test func emptyChannelHasNothingToReview() async {
        let model = model(FixturePlaylistSuggestions(mode: .empty))
        await model.load()
        #expect(model.items.isEmpty)
        #expect(model.lastScannedAt == nil)
        #expect(model.errorCode == nil)
    }

    @Test func suggestedRowLeavesOutPickedVideosAndHidesOnFailure() async {
        let row = SuggestedVideosModel(service: FixturePlaylistSuggestions(), channelID: "c", playlistID: "p")
        await row.load()
        #expect(row.items.first?.reason == .nextInSeries)
        #expect(row.items.count <= 12)
        await row.load(seed: ["fiqh-4"])
        #expect(!row.items.contains { $0.id == "fiqh-4" })

        let failing = SuggestedVideosModel(
            service: FixturePlaylistSuggestions(mode: .loadFailure), channelID: "c", playlistID: "p")
        await failing.load()
        #expect(failing.isEmpty)
    }
}
