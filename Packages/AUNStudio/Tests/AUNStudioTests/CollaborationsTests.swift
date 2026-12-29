import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// Studio's collaborations with the server's rules: the field on a video, the invitations of a channel, its settings.
@MainActor
struct CollaborationsTests {
    private func channel(_ id: String) -> CollaborationChannel { .init(id: id, name: id.uppercased()) }

    private func field(_ service: CollaborationsStub, item: CreditedItem? = .video("v1")) async -> CollaboratorsModel {
        let model = CollaboratorsModel(item: item, channelID: "a", accountID: "me", service: service)
        await model.load()
        return model
    }

    private static let list = CollaboratorList(
        revision: "r1", limit: 3,
        collaborators: [
            .init(id: "1", channel: .init(id: "b", name: "B"), state: .accepted, analytics: true),
            .init(
                id: "2", channel: .init(id: "c", name: "C"), state: .waiting,
                link: URL(string: "https://site.example/studio/collaborations/2")),
            .init(id: "3", channel: .init(id: "d", name: "D"), state: .declined),
            .init(id: "4", channel: .init(id: "e", name: "E"), state: .removed),
        ])

    @Test func asksForAJoinedVideosAnalyticsWithTheAccountOfThePage() async throws {
        let row = Collaboration(
            id: "7", state: .accepted, channel: channel("a"), ownerChannel: channel("b"), item: .init(id: "v", title: "V"),
            analytics: true)
        let service = CollaborationsStub(rows: [row])
        let model = CollaborationsModel(channelID: "a", accountID: "me", service: service)
        let shared = try await model.analytics(row, DateInterval(start: .distantPast, duration: 60))
        #expect(shared.stats.videoID == "v-7")
        #expect(shared.stats.title == "me")
        await service.fail(.refused(Refusal(code: "forbidden")))
        await #expect(throws: CoreError.self) { try await model.analytics(row, DateInterval(start: .distantPast, duration: 60)) }
    }

    // MARK: The field

    @Test func showsTheListAndSavesItInItsNewOrder() async {
        let service = CollaborationsStub(list: Self.list)
        let model = await field(service)
        #expect(model.rows.map(\.id) == ["b", "c", "d"])
        #expect(model.rows.map(\.state) == [.accepted, .waiting, .declined])
        #expect(model.used == 2)
        #expect(!model.hasChanges)

        model.move("c", by: -1)
        model.setAnalytics(false, for: "b")
        #expect(model.hasChanges)
        #expect(await model.save() == .done)
        #expect(
            await service.saves == [
                .init(
                    changes: [.init(channelId: "c", analytics: false), .init(channelId: "b", analytics: false)], revision: "r1")
            ])
        #expect(!model.hasChanges)
    }

    @Test func dragsARowOntoAnother() async {
        let model = await field(CollaborationsStub(list: Self.list))
        #expect(model.move("b", onto: "c"))
        #expect(model.rows.map(\.id) == ["c", "b", "d"])
        #expect(!model.move("text from another app", onto: "c"))
        #expect(!model.move("b", onto: "b"))
    }

    @Test func aFullListTakesNoMoreAndItsOwnChannelNever() async {
        let model = await field(CollaborationsStub(list: Self.list))
        model.add(channel("a"))
        model.add(channel("b"))
        #expect(model.used == 2)
        model.add(channel("f"))
        #expect(model.isFull)
        model.add(channel("g"))
        model.inviteAgain("d")
        #expect(model.changes.map(\.channelId) == ["b", "c", "f"])
        model.remove("f")
        model.inviteAgain("d")
        #expect(model.changes.map(\.channelId) == ["b", "c", "d"])
    }

    /// The rest is saved; the refused channel stays in the form where it was, marked.
    @Test func aRefusedChannelStaysMarkedInItsPlace() async {
        let service = CollaborationsStub(list: Self.list, refuses: ["x"])
        let model = await field(service)
        model.add(channel("x"))
        model.move("x", by: -2)
        model.move("x", by: -1)
        #expect(await model.save() == .someRefused)
        #expect(model.rows.first?.id == "x")
        #expect(model.rows.first?.state == .refused)
        #expect(model.notice?.key == "studio.collab.notInvited")
        #expect(model.problems == 1)
        #expect(model.changes.map(\.channelId) == ["b", "c"])
        #expect(!model.hasChanges)
    }

    /// Somebody else saved another list: theirs is shown and nothing of it is overwritten.
    @Test func aListChangedElsewhereIsReadAgain() async {
        let service = CollaborationsStub(list: Self.list)
        let model = await field(service)
        await service.change(.init(revision: "r9", collaborators: [.init(id: "7", channel: channel("z"), state: .accepted)]))
        model.remove("b")
        #expect(await model.save() == .failed("studio.collab.actionFailed"))
        #expect(model.rows.map(\.id) == ["z"])
        #expect(model.notice?.isError == true)
        #expect(!model.hasChanges)
        #expect(model.problems == 1)
    }

    @Test func aFailedSaveKeepsTheChanges() async {
        let service = CollaborationsStub(list: Self.list)
        let model = await field(service)
        model.remove("c")
        await service.fail(.http(status: 500))
        #expect(await model.save() == .failed("studio.collab.actionFailed"))
        #expect(model.rows.map(\.id) == ["b", "d"])
        #expect(model.hasChanges)
        #expect(model.problems == 1)
    }

    @Test func theFieldIsHiddenWhileTheFeatureIsOffAndSaysWhenItCannotBeRead() async {
        let service = CollaborationsStub(list: Self.list)
        await service.fail(.featureOff)
        #expect(await field(service).phase == .hidden)
        await service.fail(.http(status: 500))
        let failing = await field(service)
        #expect(failing.phase == .failed)
        await service.fail(nil)
        await failing.load()
        #expect(failing.phase == .ready)
    }

    @Test func anUploadKeepsItsPicksUntilTheVideoExists() async {
        let service = CollaborationsStub(list: Self.list)
        let model = await field(service, item: nil)
        #expect(model.phase == .ready)
        model.add(channel("b"))
        model.add(channel("c"))
        model.setAnalytics(true, for: "c")
        #expect(model.drafts == [.init(channel: channel("b")), .init(channel: channel("c"), analytics: true)])
        #expect(await model.save() == .done)
        #expect(await service.saves.isEmpty)
        model.replace(with: [])
        #expect(model.rows.isEmpty)
    }

    @Test func findsChannelsByNameAndLeavesOutItsOwn() async {
        let model = await field(CollaborationsStub(list: Self.list, found: [channel("a"), channel("b"), channel("f")]))
        model.query = "@f"
        await model.find()
        #expect(model.search == .idle)
        model.query = " @fa "
        await model.find()
        #expect(model.search == .found([channel("b"), channel("f")]))
        #expect(model.isAdded(channel("b")))
        #expect(!model.isAdded(channel("f")))
    }

    // MARK: The invitations

    private func row(_ id: String, _ state: CollaborationState = .waiting) -> Collaboration {
        .init(id: id, state: state, channel: channel("b"), ownerChannel: channel("a"), item: .init(id: "v-\(id)", title: id))
    }

    @Test func acceptsDeclinesAndLeaves() async {
        let service = CollaborationsStub(rows: [row("1"), row("2"), row("3", .accepted)])
        let model = CollaborationsModel(channelID: "b", accountID: "me", service: service)
        await model.load()
        #expect(model.rows.map(\.id) == ["1", "2"])
        #expect(model.waiting == 2)
        await model.answer(model.rows[0], .accept, title: "One")
        #expect(model.notice == .accepted(title: "One"))
        #expect(model.waiting == 1)
        await model.answer(model.rows[0], .decline(refuseChannel: true), title: "Two")
        #expect(model.notice == .declined)
        #expect(model.rows.isEmpty)
        #expect(await service.answers == ["1 accept", "2 decline refusing"])
        await model.show(.joined)
        #expect(model.rows.map(\.id) == ["1", "3"])
        await model.answer(model.rows[1], .withdraw, title: "Three")
        #expect(model.notice == .left(title: "Three"))
        #expect(model.waiting == 0)
    }

    /// Withdrawn by its owner in the meantime: it leaves the list and the page says so.
    @Test func aClosedInvitationIsSaidAndLeavesTheList() async {
        let service = CollaborationsStub(rows: [row("1")])
        let model = CollaborationsModel(channelID: "b", accountID: "me", service: service)
        await model.load()
        let old = model.rows[0]
        await service.close("1")
        await model.answer(old, .accept, title: "One")
        #expect(model.notice == .failed("studio.collab.invitationClosed"))
        #expect(model.rows.isEmpty)
        #expect(model.busy == nil)
    }

    @Test func anItemThatIsNotReadyStaysOpen() async {
        let service = CollaborationsStub(rows: [row("1")])
        let model = CollaborationsModel(channelID: "b", accountID: "me", service: service)
        await model.load()
        for code in ["accept_after_live", "item_not_ready"] {
            await service.failAnswers(.refused(Refusal(code: code)))
            await model.answer(model.rows[0], .accept, title: "One")
            #expect(model.notice == .failed("studio.collab.notReadyToJoin"))
            #expect(model.rows.map(\.id) == ["1"])
        }
    }

    @Test func aNoticeOpensItsInvitationOnTopOrTheJoinedList() async {
        let service = CollaborationsStub(rows: [row("1"), row("2"), row("3", .accepted), row("4", .cancelled)])
        let model = CollaborationsModel(channelID: "b", accountID: "me", service: service)
        await model.open("2")
        #expect(model.rows.map(\.id) == ["2", "1"])
        await model.open("3")
        #expect(model.view == .joined)
        await model.open("4")
        #expect(model.view == .invitations)
        #expect(model.notice == .failed("studio.collab.invitationClosed"))
        await model.open("gone")
        #expect(model.notice == .failed("studio.collab.actionFailed"))
    }

    @Test func aFeatureTurnedOffIsReported() async {
        let service = CollaborationsStub()
        await service.fail(.featureOff)
        var off = 0
        let model = CollaborationsModel(channelID: "b", accountID: "me", service: service) { off += 1 }
        await model.load()
        #expect(model.phase == .failed)
        #expect(off == 1)
    }

    // MARK: The settings

    @Test func savesOnlyWhatChanged() async {
        let service = CollaborationsStub()
        let model = CollaborationSettingsModel(channelID: "b", accountID: "me", service: service)
        await model.load()
        #expect(!model.hasChanges)
        #expect(model.refused.map(\.id) == ["y"])
        model.audience = .nobody
        model.allow("y")
        #expect(model.hasChanges)
        await model.save()
        #expect(await service.settingsSaves == [.init(whoCanInvite: .nobody, allowChannels: ["y"])])
        #expect(model.refused.isEmpty)
        #expect(!model.hasChanges)
        #expect(model.notice?.key == "studio.collab.settings.saved")
        await service.fail(.http(status: 500))
        model.showsInTabs = false
        await model.save()
        #expect(model.notice?.isError == true)
        #expect(!model.showsInTabs)
        #expect(model.hasChanges)
    }

    // MARK: Uploads

    private func upload(_ service: CollaborationsStub) async throws -> (UploadQueue, UUID) {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        try Data(repeating: 7, count: 2_000).write(to: file)
        let store = UploadStore(url: FileManager.default.temporaryDirectory.appending(path: "q-\(UUID().uuidString).json"))
        let queue = UploadQueue(studio: service, transfer: FixtureTUSTransfer(delay: .zero), store: store)
        queue.invitationDelay = .zero
        queue.setSignedInAccounts(["me"])
        var settings = UploadSettings()
        settings.collaborators = [.init(channel: channel("b"), analytics: true), .init(channel: channel("x"))]
        let job = UploadJob(
            batchID: UUID(), index: 0, file: file, ownsFile: true, fileSize: 2_000, mimeType: "video/mp4", title: "One",
            settings: settings, channelID: "a", accountID: "me")
        queue.enqueue([job])
        for _ in 0..<300 where queue.jobs.first?.state != .done || queue.jobs.first?.invitations == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        return (queue, job.id)
    }

    @Test func invitesTheChannelsOnceTheVideoExists() async throws {
        let service = CollaborationsStub(refuses: ["x"])
        let (queue, _) = try await upload(service)
        #expect(queue.jobs.first?.state == .done)
        #expect(queue.jobs.first?.invitations == .sent(refused: [channel("x")]))
        #expect(
            await service.saves.map(\.changes) == [
                [.init(channelId: "b", analytics: true), .init(channelId: "x", analytics: false)]
            ])
    }

    /// The video is up either way; only the invitations are asked for again.
    @Test func failedInvitationsLeaveTheVideoAndCanBeSentAgain() async throws {
        let service = CollaborationsStub()
        await service.fail(.http(status: 503))
        let (queue, id) = try await upload(service)
        #expect(queue.jobs.first?.state == .done)
        #expect(queue.jobs.first?.invitations == .failed)
        #expect(await service.reads == 3)
        await service.fail(nil)
        await queue.inviteAgain(id)
        #expect(queue.jobs.first?.invitations == .sent(refused: []))
    }

    /// A save replaces the whole list: what is on it by then goes back with it, and nothing goes when nobody is missing.
    @Test func aChannelAddedMeanwhileStaysAndASecondRunSendsNothing() async throws {
        let service = CollaborationsStub(
            list: .init(
                revision: "r7",
                collaborators: [
                    .init(id: "1", channel: channel("w"), state: .accepted, analytics: true),
                    .init(id: "2", channel: channel("x"), state: .waiting),
                    .init(id: "3", channel: channel("z"), state: .declined),
                ]))
        await service.loseAnswers(1)
        let (queue, _) = try await upload(service)
        #expect(queue.jobs.first?.invitations == .sent(refused: []))
        #expect(
            await service.saves == [
                .init(
                    changes: [
                        .init(channelId: "w", analytics: true), .init(channelId: "x", analytics: false),
                        .init(channelId: "b", analytics: true),
                    ], revision: "r7")
            ])
        #expect(await service.reads == 2)
    }

    @Test func aListSavedDuringTheInvitationIsReadAgain() async throws {
        let service = CollaborationsStub()
        await service.changeOnSave(
            .init(revision: "r9", collaborators: [.init(id: "1", channel: channel("w"), state: .waiting)]))
        let (queue, _) = try await upload(service)
        #expect(queue.jobs.first?.invitations == .sent(refused: []))
        #expect(await service.saves.map(\.revision) == ["r0", "r9"])
        #expect(await service.saves.last?.changes.map(\.channelId) == ["w", "b", "x"])
    }
}

/// The server's collaborations in memory: a save needs the revision it was read at.
actor CollaborationsStub: StudioServicing, CollaborationsServicing {
    struct Save: Equatable {
        let changes: [CollaboratorChange]
        let revision: String
    }
    typealias Step = @Sendable () async throws -> Void
    private(set) var saves: [Save] = []
    private(set) var answers: [String] = []
    private(set) var settingsSaves: [CollaborationSettingsChange] = []
    private(set) var reads = 0
    /// Every invitation that went out, in order: a channel invited twice is here twice.
    private(set) var invited: [String] = []
    private var readSteps: [Step] = []
    private var saveSteps: [Step] = []
    private var scheduleSteps: [Step] = []
    private(set) var schedules = 0
    private var list: CollaboratorList
    private var rows: [Collaboration]
    private let refuses: Set<String>
    private let found: [CollaborationChannel]
    private var settings = CollaborationSettings(refusedChannels: [.init(id: "y", name: "Y")])
    private var error: CoreError?
    private var answerError: CoreError?
    private var lostAnswers = 0
    private var meanwhile: CollaboratorList?

    init(
        list: CollaboratorList = .init(revision: "r0"), rows: [Collaboration] = [], refuses: Set<String> = [],
        found: [CollaborationChannel] = []
    ) {
        (self.list, self.rows, self.refuses, self.found) = (list, rows, refuses, found)
    }

    func fail(_ error: CoreError?) { self.error = error }
    /// One step for each read, before the list is given.
    func beforeReads(_ steps: [Step]) { readSteps = steps }
    /// One step for each save, when it is stored and its answer is on the way.
    func afterSaves(_ steps: [Step]) { saveSteps = steps }
    /// What each request for a publish time comes to; none works.
    func onSchedule(_ steps: [Step]) { scheduleSteps = steps }
    func mark(_ channelID: String, _ state: CollaborationState) {
        for index in list.collaborators.indices where list.collaborators[index].channel.id == channelID {
            list.collaborators[index].state = state
        }
    }
    func failAnswers(_ error: CoreError) { answerError = error }
    func change(_ list: CollaboratorList) { self.list = list }
    /// The next saves work, but nobody hears of it.
    func loseAnswers(_ count: Int) { lostAnswers = count }
    /// Somebody else saves this list just before the next save.
    func changeOnSave(_ list: CollaboratorList) { meanwhile = list }
    func close(_ id: String) { rows = rows.map { row in with(row) { if $0.id == id { $0.state = .cancelled } } } }
    private func with(_ row: Collaboration, _ edit: (inout Collaboration) -> Void) -> Collaboration {
        var row = row
        edit(&row)
        return row
    }
    private func check() throws { if let error { throw error } }

    func collaborators(of item: CreditedItem, accountID: String?) async throws -> CollaboratorList {
        reads += 1
        try check()
        if !readSteps.isEmpty { try await readSteps.removeFirst()() }
        return list
    }
    func saveCollaborators(
        _ channels: [CollaboratorChange], revision: String, of item: CreditedItem, accountID: String?
    ) async throws -> CollaboratorList {
        try check()
        saves.append(.init(changes: channels, revision: revision))
        if let meanwhile {
            list = meanwhile
            self.meanwhile = nil
        }
        guard revision == list.revision else { throw CoreError.refused(Refusal(code: Refusal.collaborationChangedElsewhere)) }
        let before = list.collaborators
        list.collaborators = channels.filter { !refuses.contains($0.channelId) }.map { change in
            var entry =
                before.first { $0.channel.id == change.channelId && $0.state.isOpen }
                ?? .init(
                    id: "n-\(change.channelId)", channel: .init(id: change.channelId, name: change.channelId), state: .waiting)
            entry.analytics = change.analytics ?? entry.analytics
            return entry
        }
        let kept = Set(before.filter(\.state.isOpen).map(\.channel.id))
        invited += list.collaborators.map(\.channel.id).filter { !kept.contains($0) }
        list.revision += "+"
        if !saveSteps.isEmpty { try await saveSteps.removeFirst()() }
        if lostAnswers > 0 {
            lostAnswers -= 1
            throw CoreError.http(status: 503)
        }
        var answer = list
        answer.refused = channels.map(\.channelId).filter(refuses.contains).map(CollaboratorList.Refused.init)
        return answer
    }
    func channelsToInvite(matching query: String, accountID: String?) async throws -> [CollaborationChannel] {
        try check()
        return found
    }
    func collaborations(
        _ view: CollaborationView, channelID: String, cursor: String?, accountID: String?
    ) async throws -> CollaborationPage {
        try check()
        let waiting = rows.filter { $0.state == .waiting }
        return .init(items: view == .invitations ? waiting : rows.filter { $0.state == .accepted }, waiting: waiting.count)
    }
    func collaboration(id: String, accountID: String?) async throws -> Collaboration {
        try check()
        guard let row = rows.first(where: { $0.id == id }) else { throw CoreError.refused(Refusal(code: "not_found")) }
        return row
    }
    func answerCollaboration(
        _ id: String, _ answer: CollaborationAnswer, accountID: String?
    ) async throws -> Collaboration {
        try check()
        if let answerError { throw answerError }
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].state.isOpen else {
            throw CoreError.refused(Refusal(code: Refusal.invitationClosed))
        }
        switch answer {
        case .accept:
            rows[index].state = .accepted
            answers.append("\(id) accept")
        case .decline(let refusing):
            rows[index].state = .declined
            answers.append("\(id) decline" + (refusing ? " refusing" : ""))
        case .withdraw:
            rows[index].state = .withdrawn
            answers.append("\(id) withdraw")
        }
        return rows[index]
    }
    func collaborationAnalytics(
        id: String, period: DateInterval, accountID: String?
    ) async throws -> SharedVideoAnalytics {
        try check()
        return .init(stats: .init(videoID: "v-\(id)", title: accountID ?? "", views: 10))
    }
    func collaborationPreview(id: String, accountID: String?) async throws -> CollaborationPreview {
        try check()
        return .init(id: id, playUrl: nil)
    }
    func collaborationCaption(_ caption: CollaborationPreview.Caption, accountID: String?) async throws -> String { "WEBVTT" }
    func collaborationSettings(
        channelID: String, refusedCursor: String?, accountID: String?
    ) async throws -> CollaborationSettings {
        try check()
        return settings
    }
    func saveCollaborationSettings(
        _ change: CollaborationSettingsChange, channelID: String, accountID: String?
    ) async throws -> CollaborationSettings {
        try check()
        settingsSaves.append(change)
        settings.whoCanInvite = change.whoCanInvite ?? settings.whoCanInvite
        settings.showInTabs = change.showInTabs ?? settings.showInTabs
        settings.refusedChannels.removeAll { change.allowChannels?.contains($0.id) == true }
        return settings
    }

    func channels() async throws -> [StudioChannel] { FixtureStudioService.channels }
    func playlists(channelID: String) async throws -> [StudioPlaylist] { [] }
    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        UploadTicket(videoID: "v1", tusSessionID: "s", chunkSize: 1 << 20)
    }
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        UploadTicket(videoID: videoID, tusSessionID: "s", chunkSize: 1 << 20)
    }
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {}
    func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        (URL(string: "https://fixtures.invalid/api/videos/tus")!, [:])
    }
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {}
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {}
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {
        schedules += 1
        if !scheduleSteps.isEmpty { try await scheduleSteps.removeFirst()() }
    }
}

/// The queue and the models never call these.
extension CollaborationsStub {
    func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        ContentPage(items: [], cursor: nil)
    }
    func contentCounts(channelID: String) async throws -> ContentCounts { [:] }
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {}
    func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult { BulkResult(items: []) }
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
