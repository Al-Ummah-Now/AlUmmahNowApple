import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ContentModelTests {
    private func settle(_ model: ContentModel) async throws {
        for _ in 0..<100 {
            if model.state == .loaded || model.state == .failed { return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func loadsATabWithCounts() async throws {
        let model = ContentModel(channelID: "fixture-channel", services: .fixtures(signedIn: true))
        model.reload()
        try await settle(model)
        // All is the default: every video that is not deleted.
        #expect(model.list == .all)
        #expect(model.items.count == 10)
        #expect(model.counts[.published] == 7)
        #expect(model.counts[.drafts] == 1)
        #expect(model.count(of: .all) == 10)
        model.list = .status(.drafts)
        try await Task.sleep(for: .milliseconds(50))
        try await settle(model)
        #expect(model.items.map(\.id) == ["fixture-content-9"])
    }

    /// Every status has a count once they load, an empty one too: "Failed (0)", «فشلت (٠)».
    @Test func emptyStatusesShowZero() async throws {
        let model = ContentModel(channelID: "fixture-channel", services: .fixtures(signedIn: true))
        #expect(model.count(of: .status(.failed)) == nil, "before the counts load the name stands alone")
        model.reload()
        try await settle(model)
        #expect(model.count(of: .status(.failed)) == 0)
        #expect(VideoFilterText.counted("Failed", 0, language: .en) == "Failed (0)")
        #expect(VideoFilterText.counted("فشلت", 0, language: .ar) == "فشلت (٠)")
        #expect(VideoFilterText.counted("Recently deleted", model.count(of: .trash), language: .en) == "Recently deleted")
    }

    @Test func failureReportRefreshKeepsALocallyFailedVideo() async throws {
        let services = StudioServices.fixtures(signedIn: true)
        let channel = "fixture-channel"
        let id = "fixture-content-1"
        let model = ContentModel(channelID: channel, services: services)
        try await services.studio.reportUploadFailure(videoID: id, reason: "Offline", channelID: channel, accountID: nil)
        model.list = .status(.failed)
        try await settle(model)
        try #require(model.items.map(\.id).contains(id))
        _ = try await services.studio.resumeUpload(videoID: id, channelID: channel)
        model.reload(retainingFailedIDs: [id])
        for _ in 0..<100 where model.count(of: .status(.failed)) != 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.count(of: .status(.failed)) == 0)
        #expect(model.items.map(\.id).contains(id))
    }

    @Test func softDeleteThenRestoreFromRecentlyDeleted() async throws {
        let services = StudioServices.fixtures(signedIn: true)
        let model = ContentModel(channelID: "fixture-channel", services: services)
        model.reload()
        try await settle(model)
        await model.delete(["fixture-content-1"])
        #expect(model.message?.key == "studio.content.deleted")
        try await Task.sleep(for: .milliseconds(50))
        try await settle(model)
        #expect(!model.items.contains { $0.id == "fixture-content-1" })
        let deleted = DeletedModel(channelID: "fixture-channel", services: services)
        await deleted.load()
        #expect(deleted.items.map(\.id) == ["fixture-content-1"])
        await deleted.restore(["fixture-content-1"])
        #expect(deleted.items.isEmpty)
        #expect(deleted.message?.key == "studio.deleted.restored")
        model.reload()
        try await Task.sleep(for: .milliseconds(50))
        try await settle(model)
        #expect(model.items.contains { $0.id == "fixture-content-1" })
    }

    @Test func bulkEditAppliesToTheSelection() async throws {
        let model = ContentModel(channelID: "fixture-channel", services: .fixtures(signedIn: true))
        model.reload()
        try await settle(model)
        model.selection = ["fixture-content-1", "fixture-content-2"]
        await model.bulkUpdate(BulkChanges(isPublic: false, addTags: ["seerah"]))
        #expect(model.selection.isEmpty)
        try await Task.sleep(for: .milliseconds(50))
        try await settle(model)
        let changed = model.items.filter { ["fixture-content-1", "fixture-content-2"].contains($0.id) }
        #expect(changed.allSatisfy { !$0.isPublic && $0.tags.contains("seerah") })
    }

    @Test func suggestionsIncludeTheChannelsOwnMatches() async throws {
        let model = ContentModel(channelID: "fixture-channel", services: .fixtures(signedIn: true))
        model.reload()
        try await settle(model)
        model.searchText = "khut"
        await model.suggest("khut")
        #expect(model.suggestions.first?.itemID == "fixture-content-1")
        await model.suggest("k")
        #expect(model.suggestions.isEmpty)
    }
}
