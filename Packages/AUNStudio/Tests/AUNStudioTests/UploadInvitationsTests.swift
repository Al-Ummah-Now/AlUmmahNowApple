import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// An upload with channels to invite that is interrupted and goes on: each channel is invited, and only once.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct UploadInvitationsTests {
    /// Where the upload is when it is interrupted.
    enum Moment: CaseIterable { case sendingBytes, readingTheList, answerOnItsWay }

    private static let hang: CollaborationsStub.Step = { try await Task.sleep(for: .seconds(600)) }

    private func channel(_ id: String) -> CollaborationChannel { .init(id: id, name: id.uppercased()) }

    private func queue(_ service: CollaborationsStub, _ transfer: ScriptedTransfer, _ store: UploadStore) -> UploadQueue {
        let queue = UploadQueue(
            studio: service, transfer: transfer, store: store, defaults: SlowUploads.defaults(),
            timing: UploadTiming.live.faster(50))
        queue.invitationDelay = .zero
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    private func job(at date: Date? = nil) throws -> UploadJob {
        var settings = UploadSettings()
        settings.scheduleAt = date
        settings.collaborators = [.init(channel: channel("b"), analytics: true), .init(channel: channel("x"))]
        return SlowUploads.job(try SlowUploads.file(bytes: 300_000), settings: settings)
    }

    private func until(_ what: () async -> Bool) async throws {
        for _ in 0..<2000 {
            if await what() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("It did not come to that")
    }

    @Test(arguments: Moment.allCases, [false, true])
    func anInterruptedUploadInvitesEachChannelOnce(_ moment: Moment, closesTheApp: Bool) async throws {
        let service = CollaborationsStub()
        let transfer = ScriptedTransfer { piece, _ in
            guard moment == .sendingBytes else { return }
            if piece.number == 2 { throw URLError(.networkConnectionLost) }
            if piece.number == 3 { try await Self.hang() }
        }
        if moment == .readingTheList { await service.beforeReads([Self.hang]) }
        if moment == .answerOnItsWay { await service.afterSaves([Self.hang]) }
        let store = SlowUploads.store()
        var queue = queue(service, transfer, store)
        queue.enqueue([try job()])
        let id = queue.jobs[0].id
        try await until {
            switch moment {
            case .sendingBytes: transfer.pieces.count == 3
            case .readingTheList: await service.reads == 1
            case .answerOnItsWay: await service.saves.count == 1
            }
        }
        if closesTheApp { queue.setSignedInAccounts([]) } else { queue.pause(id) }
        try await until { queue.tasks.isEmpty }
        #expect(queue.jobs[0].state == (closesTheApp ? .waiting : .paused))
        #expect(queue.jobs[0].invitations == nil)
        let sent = transfer.pieces.count
        if closesTheApp { queue = self.queue(service, transfer, store) } else { queue.resume(id) }
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(queue.jobs[0].invitations == .sent(refused: []))
        #expect(await service.invited == ["b", "x"])
        #expect(await service.saves.count == 1)
        #expect(transfer.creates == 1)
        if moment != .sendingBytes { #expect(transfer.pieces.count == sent) }
    }

    /// More breaks than there are tries for a server's mistake, a login that ended, and an answer that was lost: the upload
    /// waits as it does for its bytes, and none of them is sent again.
    @Test func invitationsWaitForTheInternet() async throws {
        let service = CollaborationsStub()
        let offline: CollaborationsStub.Step = { throw CoreError.offline }
        await service.beforeReads([offline, offline, offline, offline, { throw CoreError.signInRequired }])
        await service.afterSaves([{ throw URLError(.networkConnectionLost) }])
        let transfer = ScriptedTransfer()
        let queue = queue(service, transfer, SlowUploads.store())
        queue.enqueue([try job()])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(queue.jobs[0].invitations == .sent(refused: []))
        #expect(await service.invited == ["b", "x"])
        #expect(await service.reads == 7)
        #expect(transfer.pieces.map(\.size).reduce(0, +) == 300_000)
    }

    /// The first try reached the server, its answer was lost, and the channel said no before the second.
    @Test func aChannelThatDeclinedMeanwhileIsNotAskedAgain() async throws {
        let service = CollaborationsStub()
        await service.afterSaves([
            { [service] in
                await service.mark("b", .declined)
                throw CoreError.offline
            }
        ])
        let queue = queue(service, ScriptedTransfer(), SlowUploads.store())
        queue.enqueue([try job()])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].invitations == .sent(refused: []))
        #expect(await service.invited == ["b", "x"])
    }

    /// The server took the publish time, its answer was lost, and the next try is a conflict: the time that is there stays,
    /// the upload is done, its copy of the file is gone, and each channel is invited once.
    @Test(arguments: Refusal.publishIsSet.sorted()) func aPublishTimeThatIsSetAlreadyEndsTheUpload(_ code: String) async throws {
        let service = CollaborationsStub()
        await service.onSchedule([
            { throw URLError(.networkConnectionLost) }, { throw CoreError.refused(Refusal(code: Refusal.jobInProgress)) },
            { throw CoreError.refused(Refusal(code: code)) },
        ])
        let transfer = ScriptedTransfer()
        let queue = queue(service, transfer, SlowUploads.store())
        let job = try job(at: Date().addingTimeInterval(86_400))
        queue.enqueue([job])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(queue.jobs[0].scheduled)
        #expect(await service.schedules == 3)
        #expect(queue.jobs[0].invitations == .sent(refused: []))
        #expect(await service.invited == ["b", "x"])
        #expect(transfer.pieces.map(\.size).reduce(0, +) == 300_000)
        #expect(!FileManager.default.fileExists(atPath: job.file.path))
    }

    /// Asked again by hand without internet, or with the app closed meanwhile: the row still offers it.
    @Test func invitingAgainWithoutInternetCanBeTriedOnceMore() async throws {
        let service = CollaborationsStub()
        await service.fail(.http(status: 503))
        let queue = queue(service, ScriptedTransfer(), SlowUploads.store())
        queue.enqueue([try job()])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].invitations == .failed)
        await service.fail(.offline)
        await queue.inviteAgain(queue.jobs[0].id)
        #expect(queue.jobs[0].invitations == .failed)
        var closed = queue.jobs[0]
        closed.invitations = nil
        #expect(UploadQueue.restarted(closed, copies: URL(filePath: "/nowhere")).invitations == .failed)
        await service.fail(nil)
        await queue.inviteAgain(queue.jobs[0].id)
        #expect(queue.jobs[0].invitations == .sent(refused: []))
        #expect(await service.invited == ["b", "x"])
    }
}
