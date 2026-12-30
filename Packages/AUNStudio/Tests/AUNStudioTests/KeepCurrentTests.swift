import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// A server whose answers the test sets, and that can hold a read until the test lets it go.
private actor ChangingStudio: StudioServicing {
    var videos: [StudioVideo] = []
    var counts: ContentCounts = [:]
    var comments = HeldComments(items: [], total: 0)
    var failure: CoreError?
    var countsFail = false
    /// The status one video has in its editor; one that is not here does not exist.
    var statuses: [String: String] = [:]
    var pageSize = 100
    private(set) var contentReads = 0
    private(set) var asked: [String] = []
    private(set) var approved: [HeldComment] = []
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { held.count }

    func set(_ change: @Sendable (isolated ChangingStudio) -> Void) { change(self) }
    func hold() { isHolding = true }
    func letGo() {
        isHolding = false
        held.forEach { $0.resume() }
        held = []
    }
    private func wait() async {
        if isHolding { await withCheckedContinuation { held.append($0) } }
    }

    func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        contentReads += 1
        let start = cursor.flatMap(Int.init) ?? 0
        let matching = videos.filter { query.allStatuses || $0.studioStatus == query.status }
        let (failure, size) = (failure, pageSize)
        await wait()
        if let failure { throw failure }
        let end = min(matching.count, start + size)
        return ContentPage(items: Array(matching[min(start, end)..<end]), cursor: end < matching.count ? String(end) : nil)
    }
    func contentCounts(channelID: String) async throws -> ContentCounts {
        if let failure { throw failure }
        if countsFail { throw CoreError.offline }
        return counts
    }
    func contentSummary(channelID: String, accountID: String?) async throws -> ContentSummary {
        ContentSummary(
            counts: try await contentCounts(channelID: channelID), all: videos.count, needsAttention: 0, duplicates: 0)
    }
    func video(_ id: String, accountID: String?) async throws -> StudioVideo {
        asked.append(id)
        if let failure { throw failure }
        guard let status = statuses[id] else { throw CoreError.notFound }
        return StudioVideo(id: id, title: id, channelID: "c1", uploadStatus: status)
    }
    func heldComments(channelID: String, limit: Int, accountID: String) async throws -> HeldComments {
        let page = HeldComments(items: Array(comments.items.prefix(limit)), total: comments.total)
        let failure = failure
        await wait()
        if let failure { throw failure }
        return page
    }
    func moderateHeldComment(_ comment: HeldComment, action: HeldCommentModeration, channelID: String, accountID: String)
        async throws
    {
        approved.append(comment)
        comments = HeldComments(items: comments.items.filter { $0.id != comment.id }, total: comments.total - 1)
    }

    func hideCommentAuthor(userID: String, channelID: String, accountID: String) async throws {}
    func reportHeldComment(id: String, reason: CommentReportReason, description: String?, accountID: String) async throws {}
    func channels() async throws -> [StudioChannel] { FixtureStudioService.channels }
    func playlists(channelID: String) async throws -> [StudioPlaylist] { [] }
    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        UploadTicket(videoID: "new", tusSessionID: "s", chunkSize: 1 << 20)
    }
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        UploadTicket(videoID: videoID, tusSessionID: "s", chunkSize: 1 << 20)
    }
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {}
    func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        (URL(string: "https://fixtures.invalid/tus")!, [:])
    }
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {}
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {}
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {}
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {}
    func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult {
        videos.removeAll { ids.contains($0.id) }
        return BulkResult(items: [])
    }
    func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws {}
    func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?) {
        ([], nil)
    }
    func restoreVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func purgeVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats { ChannelStats(totalViews: 0) }
    func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats {
        VideoStats(videoID: videoID, title: "", views: 0)
    }
}

/// The Dashboard, Content and the upload rows are read again by themselves, and keep what they show meanwhile.
@MainActor
struct KeepCurrentTests {
    private let accountID = FixtureAccountService.creator.id
    private let owner = FixtureStudioService.channels[0]
    private let studio = ChangingStudio()

    private var services: StudioServices {
        StudioServices(
            environment: .qa, accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]), studio: studio,
            transfer: FixtureTUSTransfer(), search: FixtureSearchService())
    }

    private nonisolated func video(_ id: String, _ status: StudioStatus = .published) -> StudioVideo {
        StudioVideo(id: id, title: id, dateCreated: Date(timeIntervalSince1970: 0), studioStatus: status)
    }

    private nonisolated func comment(_ id: String, _ text: String = "First", version: String? = "v1") -> HeldComment {
        HeldComment(
            id: id, text: text, targetTitle: "Video", authorName: "Yusuf", kind: .video, targetID: "v", authorUserID: "u",
            textVersion: version)
    }

    private func until(_ condition: () async -> Bool) async {
        for _ in 0..<500 where await !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func loadedContent() async -> ContentModel {
        let model = ContentModel(channelID: "c1", services: services, accountID: accountID)
        model.reload()
        await until { model.state == .loaded }
        #expect(model.state == .loaded)
        return model
    }

    private func dashboard() async -> DashboardModel {
        let model = DashboardModel(accountID: accountID, channel: owner, services: services)
        await model.load()
        return model
    }

    // MARK: When

    @Test func aPageIsReadWhenAskedForAndEvery15SecondsWhileProcessing() async {
        let start = ContinuousClock.now
        var passed = Duration.zero
        var isProcessing = false
        var reads = 0
        let keep = KeepCurrent { start + passed }
        func tick(isUsed: Bool = true) async {
            await keep.tick(
                isProcessing: { isProcessing },
                refresh: {
                    reads += 1; return isUsed
                })
        }
        await tick()
        #expect(reads == 0, "nothing asked for it")
        keep.want()
        await tick()
        await tick()
        #expect(reads == 1)
        // In front again a moment later: not at once, but not forgotten.
        keep.want()
        passed = .seconds(2)
        await tick()
        #expect(reads == 1)
        passed = .seconds(3)
        await tick()
        #expect(reads == 2)
        passed = .seconds(60)
        await tick()
        #expect(reads == 2, "nothing is being processed")
        isProcessing = true
        await tick(isUsed: false)
        #expect(reads == 3)
        // That answer could not be used: read again, without waiting for the 15 seconds.
        passed = .seconds(63)
        await tick()
        #expect(reads == 4)
        passed = .seconds(77)
        await tick()
        #expect(reads == 4)
        passed = .seconds(78)
        await tick()
        #expect(reads == 5)
    }

    @Test func aReadThatWasCutOffIsMadeAtOnceWhenThePageIsBack() async {
        let start = ContinuousClock.now
        var reads = 0
        let keep = KeepCurrent { start }
        keep.want()
        let cut = Task {
            await keep.tick(
                isProcessing: { false },
                refresh: {
                    reads += 1; try? await Task.sleep(for: .seconds(60)); return true
                })
        }
        await until { reads == 1 }
        cut.cancel()
        await cut.value
        await keep.tick(
            isProcessing: { false },
            refresh: {
                reads += 1; return true
            })
        #expect(reads == 2)
    }

    // MARK: Content

    @Test func contentKeepsWhatItShowsWhileItIsReadAndTakesTheAnswer() async {
        await studio.set {
            $0.videos = [self.video("a", .processing)]; $0.counts = [.processing: 1]
        }
        let model = await loadedContent()
        #expect(model.isProcessing)
        await studio.set {
            $0.videos = [self.video("b"), self.video("a")]; $0.counts = [.published: 2]
        }
        await studio.hold()
        let refresh = Task { await model.refresh() }
        await until { await studio.waiting == 1 }
        #expect(model.items.map(\.id) == ["a"] && model.state == .loaded)
        await studio.letGo()
        #expect(await refresh.value)
        #expect(model.items.map(\.id) == ["b", "a"])
        #expect(model.items.last?.studioStatus == .published && !model.isProcessing)
    }

    @Test func contentStaysWhenItCannotBeRead() async {
        await studio.set {
            $0.videos = [self.video("a")]; $0.counts = [.published: 1]
        }
        let model = await loadedContent()
        await studio.set { $0.failure = .offline }
        #expect(await model.refresh())
        #expect(model.items.map(\.id) == ["a"] && model.state == .loaded)
        #expect(model.counts == [.published: 1])
        #expect(model.message == nil)
    }

    @Test func everyPageAndTheSelectionStay() async {
        await studio.set {
            $0.videos = (1...5).map { self.video("v\($0)") }; $0.pageSize = 2
        }
        let model = await loadedContent()
        await model.loadMore()
        #expect(model.items.count == 4)
        model.selection = ["v1", "v4"]
        await studio.set { $0.videos.removeFirst() }
        #expect(await model.refresh())
        #expect(model.items.map(\.id) == ["v2", "v3", "v4", "v5"])
        #expect(model.selection == ["v4"])
        #expect(model.cursor == nil)
    }

    @Test func anAnswerFromBeforeADeleteIsNotUsed() async {
        await studio.set { $0.videos = [self.video("a"), self.video("b")] }
        let model = await loadedContent()
        await studio.hold()
        let refresh = Task { await model.refresh() }
        await until { await studio.waiting == 1 }
        let deletion = Task { await model.delete(["a"]) }
        await until { await studio.waiting == 2 }
        await studio.letGo()
        await deletion.value
        #expect(await !refresh.value)
        await until { model.state == .loaded }
        #expect(model.items.map(\.id) == ["b"])
    }

    @Test func aFailedVideoKeptInItsListStaysThroughARefresh() async {
        await studio.set {
            $0.videos = [self.video("a", .failed), self.video("b", .failed)]; $0.counts = [.failed: 2]
        }
        let model = await loadedContent()
        model.list = .status(.failed)
        await until { model.state == .loaded }
        await studio.set { $0.videos = [self.video("b", .failed)] }
        model.reload(retainingFailedIDs: ["a"])
        await until { model.state == .loaded }
        #expect(await model.refresh())
        #expect(Set(model.items.map(\.id)) == ["a", "b"])
    }

    // MARK: The Dashboard

    @Test func theDashboardKeepsWhatItShowsWhileItIsReadAndWhenThatFails() async {
        await studio.set {
            $0.videos = [self.video("a", .processing), self.video("d", .drafts)]
            $0.counts = [.processing: 1, .drafts: 1]
            $0.comments = HeldComments(items: [self.comment("c")], total: 1)
        }
        let model = await dashboard()
        #expect(model.isProcessing)
        await studio.hold()
        let refresh = Task { await model.refresh() }
        await until { await studio.waiting >= 3 }
        #expect([model.recentPhase, model.heldPhase, model.queuePhase] == [.ready, .ready, .ready])
        #expect(model.recent.map(\.id) == ["a"])
        await studio.letGo()
        #expect(await refresh.value)
        await studio.set { $0.failure = .offline }
        await model.refresh()
        #expect([model.recentPhase, model.heldPhase, model.queuePhase] == [.ready, .ready, .ready])
        #expect(model.recent.map(\.id) == ["a"] && model.drafts.map(\.id) == ["d"] && model.held.total == 1)
        await studio.set {
            $0.failure = nil; $0.countsFail = true
        }
        await model.refresh()
        #expect(model.counts == [.processing: 1, .drafts: 1], "the tiles stay when only they could not be read")
        await studio.set {
            $0.countsFail = false; $0.videos = [self.video("a")]; $0.counts = [.published: 1]
        }
        await model.refresh()
        #expect(model.recent.first?.studioStatus == .published && !model.isProcessing)
        #expect(model.queuePhase == .empty)
    }

    @Test func aHeldCommentKeepsItsTextUntilSomebodyAsksForTheNewOne() async {
        await studio.set { $0.comments = HeldComments(items: [self.comment("c")], total: 1) }
        let model = await dashboard()
        let changed = comment("c", "Changed", version: "v2")
        await studio.set { $0.comments = HeldComments(items: [self.comment("n"), changed], total: 2) }
        await model.refresh()
        #expect(model.held == HeldComments(items: [comment("c"), comment("n")], total: 2), "same text, same place")
        #expect(model.rewrittenComments.isEmpty)
        // What goes back with Approve is the version that was read.
        await model.actOnHeldComment(comment("c"), action: .moderate(.approve))
        #expect(await studio.approved.map(\.textVersion) == ["v1"])

        await studio.set { $0.comments = HeldComments(items: [self.comment("n", "Newer", version: "v2")], total: 1) }
        await model.load()
        #expect(model.held.items.map(\.text) == ["Newer"])
        #expect(model.rewrittenComments == ["n"], "and the row says that the text changed")
    }

    @Test func aFailedReadSomebodyAskedForDoesNotLetTheNextOneChangeTheText() async {
        await studio.set { $0.comments = HeldComments(items: [self.comment("c")], total: 1) }
        let model = await dashboard()
        await studio.set { $0.failure = .offline }
        await model.load()
        await studio.set {
            $0.failure = nil
            $0.comments = HeldComments(items: [self.comment("c", "Changed", version: "v2")], total: 1)
        }
        await model.refresh()
        #expect(model.held.items == [comment("c")])
    }

    @Test func newerCommentsDoNotPushAwayTheOnesOnTheScreen() async {
        let shown = (1...4).map { comment("c\($0)") }
        await studio.set { $0.comments = HeldComments(items: shown, total: 4) }
        let model = await dashboard()
        await studio.set { $0.comments = HeldComments(items: [self.comment("new")] + shown, total: 5) }
        await model.refresh()
        #expect(model.held == HeldComments(items: shown, total: 5))
        // The page has all there is: one that is not on it was decided on elsewhere.
        await studio.set { $0.comments = HeldComments(items: [shown[1]], total: 1) }
        await model.refresh()
        #expect(model.held == HeldComments(items: [shown[1]], total: 1))
    }

    @Test func commentsReadBeforeADecisionAreNotUsed() async {
        await studio.set { $0.comments = HeldComments(items: [self.comment("c")], total: 1) }
        let model = await dashboard()
        await studio.hold()
        let refresh = Task { await model.refresh() }
        await until { await studio.waiting >= 3 }
        await model.actOnHeldComment(comment("c"), action: .moderate(.approve))
        await studio.letGo()
        #expect(await !refresh.value)
        #expect(model.held.items.isEmpty && model.heldPhase == .empty)
    }

    // MARK: Uploads

    private func queue(_ videoIDs: [String]) -> UploadQueue {
        let folder = FileManager.default.temporaryDirectory
        let queue = UploadQueue(
            studio: studio, transfer: FixtureTUSTransfer(),
            store: UploadStore(url: folder.appending(path: "keep-current-\(UUID().uuidString).json")),
            defaults: UserDefaults(suiteName: "keep-current-\(UUID().uuidString)")!)
        queue.jobs = videoIDs.enumerated().map { index, id in
            var job = UploadJob(
                batchID: UUID(), index: index, file: URL(filePath: "/nowhere/a.mp4"), ownsFile: false, fileSize: 1000,
                mimeType: "video/mp4", title: id, settings: UploadSettings(), channelID: owner.id, accountID: accountID)
            job.state = .done
            job.ticket = UploadTicket(videoID: id, tusSessionID: "s", chunkSize: 1 << 20)
            return job
        }
        return queue
    }

    @Test func anUploadIsFollowedUntilItsVideoIsProcessed() async {
        await studio.set { $0.statuses = ["a": "processing", "b": "failed"] }
        let queue = queue(["a", "b", "gone"])
        let ids = queue.jobs.map(\.id)
        #expect(queue.isProcessing(of: accountID) && !queue.isProcessing(of: "somebody else"))
        await queue.askOutcomes(of: accountID)
        #expect(queue.outcomes == [ids[1]: .failed, ids[2]: .deleted])
        #expect(queue.isProcessing(of: accountID))
        #expect(queue.videoChanges == 2)
        await studio.set { $0.statuses = ["a": "ready", "b": "failed"] }
        await queue.askOutcomes(of: accountID)
        #expect(queue.outcomes[ids[0]] == .ready && queue.videoChanges == 3)
        #expect(!queue.isProcessing(of: accountID))
        // Offline, a row says what it said.
        await studio.set { $0.failure = .offline }
        await queue.askOutcomes(of: accountID)
        #expect(queue.outcomes.count == 3 && queue.videoChanges == 3)
    }

    @Test func manyUploadsAreAskedAboutInTurn() async {
        let videos = (0..<15).map { "v\($0)" }
        await studio.set { $0.statuses = Dictionary(uniqueKeysWithValues: videos.map { ($0, "processing") }) }
        let queue = queue(videos)
        await queue.askOutcomes(of: accountID)
        #expect(await studio.asked.count == UploadQueue.askedAtOnce)
        await queue.askOutcomes(of: accountID)
        #expect(await Set(studio.asked) == Set(videos))
    }

    @Test func theEditorIsOfferedToWhoMayEditAndNotForADeletedVideo() async throws {
        await studio.set { $0.statuses = ["a": "failed"] }
        let queue = queue(["a", "gone"])
        #expect(queue.jobs.allSatisfy { queue.offersEdit($0, in: [owner]) })
        #expect(!queue.offersEdit(queue.jobs[0], in: []))
        await queue.askOutcomes(of: accountID)
        #expect(queue.jobs.map { queue.offersEdit($0, in: [owner]) } == [true, false])
        queue.jobs[0].state = .uploading
        #expect(!queue.offersEdit(queue.jobs[0], in: [owner]))
    }

    @Test func aRowSaysHowProcessingEnded() {
        let job = queue(["a"]).jobs[0]
        func line(_ outcome: UploadOutcome?, _ language: AppLanguage) -> String {
            UploadStatus(job, .init(outcome: outcome), L10n(language)).line
        }
        #expect(line(nil, .en) == "Uploaded. We’re getting the video ready.")
        #expect(line(.ready, .en) == "Your video has finished processing.")
        #expect(line(.failed, .en) == "Your video could not be processed.")
        #expect(line(.deleted, .en) == "This video was deleted.")
        #expect(line(.ready, .ar) == "اكتملت معالجة مرئيك.")
        #expect(line(.failed, .ar) == "تعذرت معالجة مرئيك.")
        #expect(line(.deleted, .ar) == "حُذف هذا المرئي.")
        #expect(UploadStatus(job, .init(outcome: .failed), L10n(.en)).tone == .ended)
    }
}
