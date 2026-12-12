import AUNCoreBridge
import Foundation
import Testing

@testable import AUNDesign

@MainActor
struct DuplicatesModelTests {
    @Test func selectionExcludesKeeperAndTogglesCopies() async throws {
        let model = DuplicatesModel(service: FixtureDuplicates())
        await model.compare("exact")
        let group = try #require(model.comparison)
        for video in group.members { model.toggle(video) }
        let copy = try #require(group.members.last)
        #expect(model.selected == [copy.id])
        model.toggle(copy)
        #expect(model.selected.isEmpty)
    }

    @Test func pinUpdatesRevisionAndClearsSelectedKeeper() async throws {
        let model = DuplicatesModel(service: FixtureDuplicates())
        await model.compare("exact")
        let group = try #require(model.comparison)
        let copy = try #require(group.members.last)
        model.toggle(copy)
        await model.pin(copy.id)
        #expect(model.comparison?.keeperID == copy.id)
        #expect(model.comparison?.revision != group.revision)
        #expect(model.selected.isEmpty)
    }

    @Test func staleRevisionRefreshesComparison() async throws {
        let service = FixtureDuplicates()
        let model = DuplicatesModel(service: service)
        await model.compare("exact")
        let group = try #require(model.comparison)
        let other = try #require(group.members.last)
        let fresh = try await service.keep(id: group.id, revision: group.revision, keeperID: other.id, key: UUID())
        await model.pin(group.suggestedKeeperID)
        #expect(model.errorCode == "stale_revision")
        #expect(model.comparison?.revision == fresh.revision)
        #expect(model.comparison?.keeperID == other.id)
    }

    @Test func bulkWithNoMatchesDoesNotQueueRemoval() async throws {
        let service = FixtureDuplicates()
        let group = try await service.group(id: "exact")
        try await service.dismiss(id: group.id, revision: group.revision, key: UUID())
        let model = DuplicatesModel(service: service)
        await model.load()
        await model.previewBulk()
        let preview = try #require(model.preview)
        #expect(preview.id == nil)
        #expect(preview.videoCount == 0)
        await model.removeBulk(preview)
        #expect(model.job == nil)
    }

    @Test func ownFailedScanCanBeRetried() async throws {
        let model = DuplicatesModel(service: FixtureDuplicates(failScan: true))
        await model.scan()
        let originalID = try #require(model.job?.id)
        #expect(model.job?.status == .queued)
        await model.observeJob()
        #expect(model.job?.status == .failed)
        #expect(model.canRetryJob)
        await model.retryJob()
        #expect(model.job?.id != originalID)
        await model.observeJob()
        #expect(model.job?.status == .succeeded)
        #expect(model.lastScannedAt != nil)
    }

    @Test func sourceSizeUsesFullArabicUnits() {
        #expect(DisplayFormat.fileSize(265_000_000, .ar) == "٢٦٥ ميغابايت")
        #expect(DisplayFormat.fileSize(1_400_000_000, .ar) == "١٫٤ غيغابايت")
    }

    @Test func featureKeysAreIndependentAndFailClosed() throws {
        let decoded = try JSONDecoder().decode(
            UserFeatures.self, from: Data(#"{"features":{"duplicates":true,"studioDuplicates":false}}"#.utf8))
        #expect(decoded.isOn(.duplicates))
        #expect(!decoded.isOn(.studioDuplicates))
        #expect(!UserFeatures.none.isOn(.duplicates))
        #expect(!UserFeatures.none.isOn(.studioDuplicates))
    }

    @Test func playlistKeepsSelectedOccurrence() async throws {
        let model = DuplicatesModel(service: FixtureDuplicates(), collection: .watchLater)
        await model.load()
        let group = try #require(model.entries.first)
        let second = try #require(group.entries.last)
        model.keepEntry(second, in: group)
        #expect(model.playlistSelection.first?.keeperEntryID == second.id)
        #expect(model.playlistSelection.first?.removeEntryIDs == ["first"])
        await model.removeEntries()
        await model.observeJob()
        #expect(model.job?.status == .succeeded)
        #expect(model.entries.isEmpty)
    }
}
