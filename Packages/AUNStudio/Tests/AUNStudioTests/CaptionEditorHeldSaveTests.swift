import AUNCoreBridge
import AUNDesign
import Foundation
import Testing
@testable import AUNStudio

/// Captions whose saves stay on their way until the test lets them through.
private actor HeldCaptions: CaptionsServicing {
    struct Request: Equatable {
        var baseVersion: Int
        var text: String?
    }
    private(set) var saves: [Request] = []
    private(set) var published: [Request] = []
    private var version = CaptionVersion(
        id: "cv_1", number: 1, language: "en", kind: .transcribe, revision: 1, state: .ready, cueCount: 1, published: false)
    private var cues = [CaptionCue(id: "a", startMs: 0, endMs: 1_000, segments: [.speech("first")])]
    private var held: [CheckedContinuation<Void, Never>] = []

    /// Waits until the save with this number (from 1) is on its way.
    func arrival(of number: Int) async {
        while saves.count < number { await Task.yield() }
    }
    func letThrough() { if !held.isEmpty { held.removeFirst().resume() } }
    /// Someone else saved this version meanwhile.
    func isSavedElsewhere() { version.revision += 1 }

    func captionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersionText {
        CaptionVersionText(version: version, cues: cues)
    }
    func saveCaptionVersion(
        videoID: String, id: String, baseVersion: Int, cues: [CaptionCue], channelID: String?
    ) async throws -> CaptionVersion {
        await withCheckedContinuation {
            held.append($0)
            saves.append(Request(baseVersion: baseVersion, text: cues.first?.speechText))
        }
        // As the real request does when the task that made it is cancelled.
        try Task.checkCancellation()
        guard baseVersion == version.revision else { throw CoreError.conflict("draft_conflict") }
        version.revision += 1
        self.cues = cues
        return version
    }
    func publishCaptionVersion(
        videoID: String, id: String, baseVersion: Int, channelID: String?
    ) async throws -> CaptionVersion {
        guard baseVersion == version.revision else { throw CoreError.conflict("draft_conflict") }
        published.append(Request(baseVersion: baseVersion, text: cues.first?.speechText))
        return version
    }

    func captionVersions(videoID: String, channelID: String?) async throws -> CaptionVersionList { throw CoreError.notFound }
    func deleteCaptionVersion(videoID: String, id: String, channelID: String?) async throws { throw CoreError.notFound }
    func unpublishCaptionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersion {
        throw CoreError.notFound
    }
    func downloadCaptionVersion(
        videoID: String, id: String, format: CaptionFileFormat, channelID: String?
    ) async throws -> Data { throw CoreError.notFound }
    func captionJobs(videoID: String, channelID: String?) async throws -> [CaptionJob] { [] }
    func startCaptionJob(videoID: String, language: String, requestID: UUID, channelID: String?) async throws -> CaptionJob {
        throw CoreError.notFound
    }
    func startCaptionTranslations(
        videoID: String, source: CaptionVersion, languages: [String], requestID: UUID, channelID: String?
    ) async throws -> [CaptionJob] { throw CoreError.notFound }
    func cancelCaptionJob(videoID: String, jobID: String, channelID: String?) async throws -> CaptionJob {
        throw CoreError.notFound
    }
    func captionMinutes(videoID: String, channelID: String?) async throws -> CaptionMinutes { throw CoreError.notFound }
    func submitOnDeviceTranscript(
        videoID: String, language: String, transcript: OnDeviceTranscript, channelID: String?
    ) async throws -> Int { throw CoreError.notFound }
}

/// Edits made while a save is on its way.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CaptionEditorHeldSaveTests {
    private let captions = HeldCaptions()

    private func editor() async throws -> CaptionEditorModel {
        var services = StudioServices.fixtures(signedIn: true)
        services.captions = captions
        let opened = try await captions.captionVersion(videoID: "v", id: "cv_1", channelID: nil).version
        let model = CaptionEditorModel(videoID: "v", channelID: "c", version: opened, services: services)
        await model.load()
        return model
    }

    private func type(_ text: String, in model: CaptionEditorModel) {
        // Each text is a step of its own: no two are typed within the same moment.
        model.setText(text, cue: 0, segment: 0, now: Date(timeIntervalSince1970: Double(model.editCount) * 10))
    }

    @Test func anEditDuringASaveStaysUnsavedAndCanBeUndone() async throws {
        let model = try await editor()
        type("second", in: model)
        async let saved = model.saveNow()
        await captions.arrival(of: 1)
        #expect(model.save == .saving)
        type("third", in: model)
        await captions.letThrough()
        #expect(await saved)
        #expect(await captions.saves == [.init(baseVersion: 1, text: "second")])
        #expect(model.cues[0].speechText == "third")
        #expect(model.save == .unsaved)
        model.undo()
        #expect(model.cues[0].speechText == "second")
        model.undo()
        #expect(model.cues[0].speechText == "first", "undo goes back past the save")
        model.redo()
        #expect(await model.saveNow(), "back to what was saved: nothing to send")
        #expect(model.save == .saved)
        #expect(await captions.saves.count == 1)
    }

    /// The view cancels the task of the edit before on each edit, and with it only the wait.
    @Test func autoSaveSendsTheEditMadeDuringTheSaveBefore() async throws {
        let model = try await editor()
        type("second", in: model)
        let first = Task { await model.saveAfterEdit(delay: .zero) }
        await captions.arrival(of: 1)
        type("third", in: model)
        first.cancel()
        let second = Task { await model.saveAfterEdit(delay: .zero) }
        await captions.letThrough()
        await captions.arrival(of: 2)
        await captions.letThrough()
        await first.value
        await second.value
        #expect(await captions.saves == [.init(baseVersion: 1, text: "second"), .init(baseVersion: 2, text: "third")])
        #expect(model.save == .saved)
    }

    @Test func aCancelledWaitSavesNothing() async throws {
        let model = try await editor()
        type("second", in: model)
        let wait = Task { await model.saveAfterEdit(delay: .seconds(60)) }
        wait.cancel()
        await wait.value
        #expect(await captions.saves.isEmpty)
        #expect(model.save == .unsaved)
    }

    /// Closing asks only then: everything else is saved on the way out.
    @Test func editsAreLostOnlyWhereTheirSaveDidNotGoThrough() async throws {
        let model = try await editor()
        #expect(!model.losesEdits)
        type("second", in: model)
        #expect(!model.losesEdits, "closing saves it first")
        await captions.isSavedElsewhere()
        async let saved = model.saveAll()
        await captions.arrival(of: 1)
        await captions.letThrough()
        #expect(await !saved)
        #expect(model.save == .conflict)
        #expect(model.losesEdits)
    }

    @Test func publishIncludesTheEditMadeDuringItsSave() async throws {
        let model = try await editor()
        type("second", in: model)
        async let published = model.publish()
        await captions.arrival(of: 1)
        type("third", in: model)
        // The auto-save of that edit comes in while Publish is still at work.
        async let autoSaved: Void = model.saveAfterEdit(delay: .zero)
        await captions.letThrough()
        await captions.arrival(of: 2)
        #expect(await captions.published.isEmpty, "the last edit is not saved yet")
        await captions.letThrough()
        #expect(await published)
        await autoSaved
        #expect(await captions.saves.map(\.text) == ["second", "third"])
        #expect(await captions.published == [.init(baseVersion: 3, text: "third")])
        #expect(model.save == .saved)
    }
}
