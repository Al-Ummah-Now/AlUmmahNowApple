import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// The Videos filter bar's model (VIDEO-FILTERS.md): one set of filters, All by default, deselect by tapping again,
/// chips and Clear all, Needs attention and Has duplicates, and an older server that knows none of the new views.
@MainActor
struct VideoFiltersTests {
    private func loaded(_ services: StudioServices = .fixtures(signedIn: true)) async throws -> ContentModel {
        let model = ContentModel(channelID: "fixture-channel", services: services)
        model.reload()
        try await settle(model)
        return model
    }

    private func settle(_ model: ContentModel, until done: () -> Bool = { true }) async throws {
        try await Task.sleep(for: .milliseconds(20))
        for _ in 0..<200 {
            if model.state == .loaded && done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func allIsTheDefaultWithItsCountAndNothingIsSet() async throws {
        let model = try await loaded()
        #expect(model.list == .all)
        #expect(model.defaultList == .all)
        #expect(model.lists.first == .all)
        #expect(model.lists.contains(.needsAttention))
        #expect(model.lists.last == .trash)
        #expect(model.count(of: .all) == 10)
        #expect(model.count(of: .needsAttention) == 3)
        #expect(model.setCount == 0)
        #expect(!model.hasAnythingToClear)
        #expect(model.query.statusValue == "all")
    }

    @Test func tappingTheChosenStatusOrValueAgainDeselectsIt() async throws {
        let model = try await loaded()
        model.choose(.status(.drafts))
        #expect(model.list == .status(.drafts))
        #expect(model.statusIsSet)
        model.choose(.status(.drafts))
        #expect(model.list == .all, "back to All")

        model.choose(.visibility, "private")
        #expect(model.filters.visibility == .private)
        model.choose(.visibility, "private")
        #expect(model.filters.visibility == .all, "back to Any")

        model.choose(.duplicates, "true")
        #expect(model.filters.duplicates)
        model.choose(.duplicates, "true")
        #expect(!model.filters.duplicates)
    }

    @Test func chipsCountAndClearAllKeepsTheSort() async throws {
        let model = try await loaded()
        model.sort = .views
        model.choose(.status(.published))
        model.choose(.visibility, "public")
        model.choose(.uploaded, "30d")
        #expect(model.activeFilters == [.visibility, .uploaded])
        #expect(model.setCount == 3, "the status chip counts too")
        model.searchText = "kahf"
        model.clearAll()
        #expect(model.list == .all)
        #expect(model.filters == VideoFilters())
        #expect(model.searchText.isEmpty)
        #expect(model.sort == .views)
        #expect(model.setCount == 0)
    }

    @Test func removingOneChipLeavesTheOthers() {
        var filters = VideoFilters()
        filters.set(.type, "shorts")
        filters.set(.language, "ar")
        filters.clear(.type)
        #expect(filters.active == [.language])
        filters.set(.visibility, "nonsense")
        #expect(filters.visibility == .all, "an unknown value reads as the default")
    }

    @Test func needsAttentionListsEveryStatusWithReasons() async throws {
        let model = try await loaded()
        model.list = .needsAttention
        try await settle(model) { model.items.count == 3 }
        #expect(Set(model.items.map(\.id)) == ["fixture-content-4", "fixture-content-7", "fixture-content-9"])
        #expect(model.items.allSatisfy { !$0.attention.isEmpty })
        #expect(model.query.statusValue == "needs_attention")
        // A draft and published videos together: the rows say their own status.
        #expect(Set(model.items.compactMap(\.studioStatus)) == [.published, .drafts])
    }

    @Test func hasDuplicatesFiltersWithinTheStatusAndShowsItsCount() async throws {
        let model = try await loaded()
        #expect(model.summary.duplicates == 1)
        #expect(model.offeredFilters.contains(.duplicates))
        model.choose(.duplicates, "true")
        try await settle(model) { model.items.count == 1 }
        #expect(model.items.map(\.id) == ["fixture-content-7"])
        #expect(model.items.first?.duplicateGroupID == "fixture-duplicate-group")
        #expect(model.query.queryItems.contains(URLQueryItem(name: "duplicates", value: "true")))
        model.choose(.status(.drafts))
        try await settle(model) { model.items.isEmpty }
        #expect(model.items.isEmpty)
    }

    /// A server from before Needs attention: Published is the default, and no new view or filter is offered or sent.
    @Test func anOlderServerFallsBackToPublishedAndNeverGetsTheNewParameters() async throws {
        let services = StudioServices.fixtures(
            signedIn: true, featuresOff: [FixtureStudioService.olderContentServer])
        let model = try await loaded(services)
        try await settle(model) { model.list == .status(.published) }
        #expect(model.list == .status(.published))
        #expect(model.defaultList == .status(.published))
        #expect(!model.lists.contains(.all))
        #expect(!model.lists.contains(.needsAttention))
        #expect(!model.offeredFilters.contains(.uploaded))
        #expect(!model.offeredFilters.contains(.duplicates))
        #expect(model.items.count == 7)
        // Even if set, they are never sent.
        model.filters.uploaded = .week
        model.filters.duplicates = true
        let names = model.query.queryItems.map(\.name)
        #expect(!names.contains("uploaded"))
        #expect(!names.contains("duplicates"))
        #expect(model.query.statusValue == "published")
        #expect(model.setCount == 0)
    }

    @Test func titleSuggestionIsOnlyForRolesThatEdit() async throws {
        let model = try await loaded()
        #expect(model.offeredFilters.contains(.hasTitleSuggestion))
        model.canEdit = { false }
        #expect(!model.offeredFilters.contains(.hasTitleSuggestion))
    }

    @Test func trashIsOnlyForRolesThatDeleteAndIgnoresTheFilters() async throws {
        let model = try await loaded()
        model.canDelete = { false }
        #expect(!model.lists.contains(.trash))
        model.canDelete = { true }
        model.choose(.visibility, "private")
        model.list = .trash
        #expect(model.list == .trash)
        #expect(model.count(of: .trash) == nil, "Recently deleted shows no count")
    }

    @Test func eachReasonOpensWhereItIsFixed() {
        #expect(AttentionTarget(.failed) == .list(.status(.failed)))
        #expect(AttentionTarget(.notApproved) == .list(.status(.notApproved)))
        #expect(AttentionTarget(.stuck) == .list(.status(.processing)))
        #expect(AttentionTarget(.duplicate) == .duplicates)
        for reason in [StudioAttentionReason.captionFailed, .placeholderTitle, .missingThumbnail, .thumbnailMismatch, .delivery] {
            #expect(AttentionTarget(reason) == .edit)
        }
    }

    @Test func theQuerySendsTheWebParametersAndLeavesDefaultsOut() {
        var filters = VideoFilters()
        let plain = filters.query(list: .all, text: "", sort: .newest, offered: Set(VideoFilters.Key.allCases))
        #expect(plain.queryItems.map(\.name) == ["status", "sort", "limit"])
        filters.set(.visibility, "public")
        filters.set(.type, "shorts")
        filters.set(.duration, "long")
        filters.set(.uploaded, "90d")
        filters.set(.category, "khutbah")
        filters.set(.language, "ar")
        filters.set(.duplicates, "true")
        filters.set(.hasTitleSuggestion, "true")
        let query = filters.query(
            list: .status(.drafts), text: " kahf ", sort: .views, offered: Set(VideoFilters.Key.allCases))
        let items = Dictionary(uniqueKeysWithValues: query.queryItems.map { ($0.name, $0.value ?? "") })
        #expect(
            items == [
                "status": "drafts", "sort": "views", "limit": "30", "q": "kahf", "visibility": "public", "type": "shorts",
                "duration": "long", "uploaded": "90d", "category": "khutbah", "language": "ar", "duplicates": "true",
                "hasTitleSuggestion": "true",
            ])
    }
}

@MainActor
struct VideoFiltersWebStateTests {
    @Test func aWebURLsFiltersOpenTheSameList() {
        let model = ContentModel(channelID: "fixture-channel", services: .fixtures(signedIn: true))
        model.apply(webQuery: "status=drafts&visibility=public&uploaded=30d&duplicates=true&sort=views&type=nonsense")
        #expect(model.list == .status(.drafts))
        #expect(model.filters.visibility == .public)
        #expect(model.filters.uploaded == .month)
        #expect(model.filters.duplicates)
        #expect(model.filters.type == .all)
        #expect(model.sort == .views)
        model.apply(webQuery: "status=needs_attention")
        #expect(model.list == .needsAttention)
        #expect(model.filters == VideoFilters())
    }
}
