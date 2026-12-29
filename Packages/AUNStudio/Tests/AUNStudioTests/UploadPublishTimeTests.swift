import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// A publish time that passes while the upload waits: the upload is done, the video stays private, and the row asks for a
/// new time.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct UploadPublishTimeTests {
    private static let refused: CollaborationsStub.Step = {
        throw CoreError.refused(Refusal(code: Refusal.badPublishTime))
    }

    private func queue(_ service: CollaborationsStub, _ store: UploadStore, _ transfer: ScriptedTransfer = ScriptedTransfer())
        -> UploadQueue
    {
        let queue = UploadQueue(
            studio: service, transfer: transfer, store: store, defaults: SlowUploads.defaults(),
            timing: UploadTiming.live.faster(50))
        queue.invitationDelay = .zero
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    private func job(in seconds: TimeInterval, inviting: Bool = true) throws -> UploadJob {
        var settings = UploadSettings()
        settings.scheduleAt = Date().addingTimeInterval(seconds)
        if inviting { settings.collaborators = ["b", "x"].map { .init(channel: .init(id: $0, name: $0)) } }
        return SlowUploads.job(try SlowUploads.file(bytes: 1000), settings: settings)
    }

    /// Past, closer than the server allows, or still ahead by this device's clock, which is a month
    /// behind; with channels to invite and without. The same after a new start of the app.
    @Test(arguments: [-3600, 240, 2_592_000] as [TimeInterval], [true, false])
    func aPassedTimeEndsTheUploadAndAsksForANewOne(_ seconds: TimeInterval, inviting: Bool) async throws {
        let service = CollaborationsStub()
        await service.onSchedule([Self.refused])
        let store = SlowUploads.store()
        let first = queue(service, store)
        let job = try job(in: seconds, inviting: inviting)
        first.enqueue([job])
        try await settled(first, within: .seconds(20))
        for queue in [first, queue(service, store)] {
            let job = queue.jobs[0]
            #expect(job.state == .done, "\(job.failure ?? "")")
            #expect(job.needsPublishTime && !job.scheduled)
            #expect(job.invitations == (inviting ? .sent(refused: []) : nil))
            for (language, words) in [
                (AppLanguage.en, "The publish time has passed. Choose a new one."), (.ar, "مضى وقت النشر. اختر وقتًا جديدًا."),
            ] {
                let status = queue.status(of: job, isSignedOut: false, L10n(language))
                #expect(status.line == words)
                #expect(status.action == .chooseTime)
                #expect(UploadNotices.publishTime(job, L10n(language)) == .init(title: job.title, body: words))
            }
            queue.clearFinished(for: "a1")
            #expect(queue.jobs.count == 1, "it still needs the person")
        }
        #expect(await service.schedules == 1)
        #expect(await service.invited == (inviting ? ["b", "x"] : []))
        #expect(!FileManager.default.fileExists(atPath: job.file.path))
    }

    /// The app is closed between the refused time and the invitations.
    @Test func closingTheAppBeforeTheInvitationsLosesNothing() async throws {
        let service = CollaborationsStub()
        await service.onSchedule([Self.refused])
        await service.beforeReads([{ try await Task.sleep(for: .seconds(600)) }])
        let store = SlowUploads.store()
        let first = queue(service, store)
        first.enqueue([try job(in: -60)])
        for _ in 0..<2000 where await service.reads == 0 { try await Task.sleep(for: .milliseconds(5)) }
        first.setSignedInAccounts([])
        for _ in 0..<2000 where !first.tasks.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(first.jobs[0].state == .waiting)
        let second = queue(service, store)
        try await settled(second, within: .seconds(20))
        #expect(second.jobs[0].state == .done && second.jobs[0].needsPublishTime)
        #expect(await service.schedules == 1)
        #expect(await service.invited == ["b", "x"])
    }

    /// The same code for another reason: about a year ahead, or more. It keeps its own words.
    @Test(arguments: [364.0, 400]) func aDateTooFarAheadIsNotCalledPassed(_ days: Double) async throws {
        let service = CollaborationsStub()
        await service.onSchedule([Self.refused])
        let queue = queue(service, SlowUploads.store())
        queue.enqueue([try job(in: days * 86_400)])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .failed)
        #expect(queue.jobs[0].failure == "studio.upload.error.invalid")
        #expect(!queue.jobs[0].needsPublishTime)
        #expect(await service.invited.isEmpty)
    }

    /// Also when the form is opened just before a full hour.
    @Test(arguments: [0, 20, 29, 30, 31, 55, 59]) func theOfferedTimeIsNeverTooClose(_ minute: Int) throws {
        let hour = try #require(Calendar.current.dateInterval(of: .hour, for: Date())).start
        let now = hour.addingTimeInterval(Double(minute) * 60 + 30)
        let offered = UploadComposer.earliestSchedule(from: now)
        #expect((30 * 60...90 * 60).contains(offered.timeIntervalSince(now)))
        #expect(Calendar.current.component(.minute, from: offered) == 0)
    }

    @Test func aNewTimeIsSetFromTheRow() async throws {
        let service = CollaborationsStub()
        await service.onSchedule([Self.refused, { throw CoreError.offline }, Self.refused])
        let store = SlowUploads.store()
        let queue = queue(service, store)
        queue.enqueue([try job(in: -60)])
        try await settled(queue, within: .seconds(20))
        let (id, l10n) = (queue.jobs[0].id, L10n(.en))
        let date = Date().addingTimeInterval(7200)
        let tooSoon = "Pick a publish time at least 10 minutes from now."
        #expect(await queue.choosePublishTime(date, for: id, l10n) == l10n("studio.error.offline"))
        #expect(await queue.choosePublishTime(date, for: id, l10n) == tooSoon)
        #expect(queue.jobs[0].needsPublishTime)
        #expect(await queue.choosePublishTime(date, for: id, l10n) == nil)
        for queue in [queue, self.queue(service, store)] {
            let job = queue.jobs[0]
            #expect(!job.needsPublishTime && job.scheduled && job.isFinished)
            let kept = try #require(job.scheduleDate)
            #expect(abs(kept.timeIntervalSince(date)) < 1)
            #expect(queue.status(of: job, isSignedOut: false, l10n).line.hasPrefix("Uploaded. Publishes"))
        }
        #expect(await service.invited == ["b", "x"])
    }

    /// Set on the website meanwhile: that stays, and no time is named that may be wrong.
    @Test func aTimeSetElsewhereMeanwhileStays() async throws {
        let service = CollaborationsStub()
        await service.onSchedule([Self.refused, { throw CoreError.refused(Refusal(code: "SCH004")) }])
        let queue = queue(service, SlowUploads.store())
        queue.enqueue([try job(in: -60)])
        try await settled(queue, within: .seconds(20))
        #expect(await queue.choosePublishTime(Date().addingTimeInterval(7200), for: queue.jobs[0].id, L10n(.en)) == nil)
        let status = queue.status(of: queue.jobs[0], isSignedOut: false, L10n(.en))
        #expect(status.line == L10n(.en)("studio.upload.state.done"))
        #expect(status.action == nil)
    }
}
