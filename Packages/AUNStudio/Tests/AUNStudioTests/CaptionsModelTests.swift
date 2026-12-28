import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// A captions server for one test: what it answers, and what it was asked.
private actor CaptionsStub: CaptionsServicing {
    var list: CaptionVersionList
    var jobs: [CaptionJob]
    var failures: [CoreError] = []
    private(set) var requests: [UUID] = []
    private(set) var sent: [OnDeviceTranscript] = []
    private(set) var translated: [(source: String, languages: [String])] = []

    init(_ versions: [CaptionVersion], jobs: [CaptionJob] = []) {
        list = CaptionVersionList(versions: versions)
        self.jobs = jobs
    }

    func fail(_ errors: CoreError...) { failures = errors }
    private func answer() throws { if !failures.isEmpty { throw failures.removeFirst() } }

    func captionVersions(videoID: String, channelID: String?) async throws -> CaptionVersionList { list }
    func captionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersionText {
        throw CoreError.notFound
    }
    func saveCaptionVersion(
        videoID: String, id: String, baseVersion: Int, cues: [CaptionCue], channelID: String?
    ) async throws -> CaptionVersion { throw CoreError.notFound }
    func deleteCaptionVersion(videoID: String, id: String, channelID: String?) async throws { try answer() }
    func publishCaptionVersion(
        videoID: String, id: String, baseVersion: Int, channelID: String?
    ) async throws -> CaptionVersion {
        try answer()
        return list.versions[0]
    }
    func unpublishCaptionVersion(videoID: String, id: String, channelID: String?) async throws -> CaptionVersion {
        try answer()
        return list.versions[0]
    }
    func downloadCaptionVersion(
        videoID: String, id: String, format: CaptionFileFormat, channelID: String?
    ) async throws -> Data { Data() }
    func captionJobs(videoID: String, channelID: String?) async throws -> [CaptionJob] { jobs }
    func startCaptionJob(videoID: String, language: String, requestID: UUID, channelID: String?) async throws -> CaptionJob {
        requests.append(requestID)
        try answer()
        let job = CaptionJob(id: "j\(requests.count)", language: language, versionID: "cv_new\(requests.count)", status: .queued)
        jobs.insert(job, at: 0)
        return job
    }
    func startCaptionTranslations(
        videoID: String, source: CaptionVersion, languages: [String], requestID: UUID, channelID: String?
    ) async throws -> [CaptionJob] {
        requests.append(requestID)
        translated.append((source.id, languages))
        try answer()
        return []
    }
    func cancelCaptionJob(videoID: String, jobID: String, channelID: String?) async throws -> CaptionJob {
        throw CoreError.notFound
    }
    func captionMinutes(videoID: String, channelID: String?) async throws -> CaptionMinutes { CaptionMinutes(unlimited: true) }
    func submitOnDeviceTranscript(
        videoID: String, language: String, transcript: OnDeviceTranscript, channelID: String?
    ) async throws -> Int {
        sent.append(transcript)
        try answer()
        return transcript.segments.count
    }
}

@MainActor
struct CaptionsModelTests {
    private func model() -> CaptionsModel {
        let model = CaptionsModel(
            videoID: "fixture-content-1", channelID: "fixture-channel", videoLanguage: "ar",
            services: .fixtures(signedIn: true))
        model.pause = { _ in }
        return model
    }

    private func model(_ stub: CaptionsStub, videoLanguage: String? = "ar") -> CaptionsModel {
        var services = StudioServices.fixtures(signedIn: true)
        services.captions = stub
        let model = CaptionsModel(videoID: "v", channelID: "c", videoLanguage: videoLanguage, services: services)
        model.pause = { _ in }
        return model
    }

    private func version(
        _ number: Int, _ language: String = "ar", _ state: CaptionVersion.State = .ready, kind: CaptionKind = .transcribe,
        published: Bool = false, job: String? = nil, from source: String? = nil
    ) -> CaptionVersion {
        CaptionVersion(
            id: "cv_\(language)\(number)", number: number, language: language, kind: kind, state: state,
            cueCount: state == .ready ? 3 : 0, jobID: job, sourceVersionID: source,
            sourceLanguage: kind == .translate ? "ar" : nil, published: published)
    }

    @Test func refreshLoadsVersionsPerLanguageAndMinutes() async {
        let model = model()
        await model.refresh()
        #expect(model.load == .loaded)
        #expect(model.groups.map(\.language) == ["ar", "en"])
        #expect(model.groups[0].versions.map(\.number) == [4, 3, 2, 1])
        #expect(model.groups[0].published?.number == 3)
        #expect(model.groups[0].shortlist.map(\.number) == [4, 3, 2])
        #expect(model.groups[0].hasMore)
        #expect(!model.groups[1].hasMore)
        #expect(model.minutes?.remaining == 216)
        #expect(!model.isWorking)
    }

    @Test func theVideosOwnLanguageComesFirst() async {
        let stub = CaptionsStub([version(1, "ar"), version(1, "ur"), version(1, "en")])
        let model = model(stub, videoLanguage: "ur")
        await model.refresh()
        #expect(model.groups.map(\.language) == ["ur", "ar", "en"])
    }

    /// A failed run says why and never pushes a good version out of the short list.
    @Test func failuresNeverHideGoodVersions() {
        let group = CaptionLanguageGroup(
            language: "ar",
            versions: [
                version(8, state: .inProgress), version(7, state: .failed), version(6), version(5, state: .failed), version(4),
                version(3), version(2),
            ])
        #expect(group.shortlist.map(\.number) == [8, 7, 6, 4, 3])
        #expect(group.hasMore)
    }

    private func version(_ number: Int, state: CaptionVersion.State) -> CaptionVersion { version(number, "ar", state) }

    /// The run knows first: its state shows on its version, matched by either id.
    @Test func aRunsStateShowsOnItsVersion() async {
        let stub = CaptionsStub(
            [version(4, state: .inProgress), version(3, "ar", .inProgress, job: "b"), version(2, "ar", .inProgress, job: "c")],
            jobs: [
                CaptionJob(id: "a", language: "ar", versionID: "cv_ar4", status: .failed, error: "no_speech"),
                CaptionJob(id: "b", language: "ar", status: .cancelled),
                CaptionJob(id: "c", language: "ar", status: .extracting),
                CaptionJob(id: "d", language: "en", status: .queued),
                CaptionJob(id: "old", language: "fr", status: .failed),
            ])
        let model = model(stub)
        await model.refresh()
        #expect(model.versions.map(\.jobID) == ["d", nil, "c"])
        #expect(model.versions.map(\.state) == [.inProgress, .failed, .inProgress])
        #expect(
            CaptionsModel.failureKey(model.versions[1], model.job(of: model.versions[1])) == "studio.captions.failed.no_speech")
        #expect(CaptionWords.title(model.versions[0], L10n(.en)) == "New version")
        #expect(model.isWorking)
    }

    /// Every failure the server names has words in both languages, and an unknown one never shows its code.
    @Test func everyFailureHasWords() {
        let failed = version(1, state: .failed)
        for code in [
            "audio_unavailable", "transcription_failed", "no_speech", "language_unsupported", "video_gone", "source_missing",
            "source_changed", "translation_failed", "transcript_gone", "failed", "something_new",
        ] {
            let key = CaptionsModel.failureKey(failed, CaptionJob(id: "j", language: "ar", status: .failed, error: code))
            #expect(!key.contains("something_new"))
            for language in AppLanguage.allCases { #expect(!L10n(language)(key).contains("⟦"), "\(key)") }
        }
        var gone = failed
        gone.error = "transcript_gone"
        #expect(CaptionsModel.failureKey(gone, nil) == "studio.captions.failed.transcript_gone")
        #expect(
            CaptionsModel.failureKey(version(1, "en", .failed, kind: .translate), nil)
                == "studio.captions.failed.translation_failed")
    }

    @Test func transcribingAgainAlwaysMakesANewVersion() async {
        let model = model()
        await model.refresh()
        await model.transcribe(language: "ar")
        await model.transcribe(language: "ar")
        #expect(model.groups[0].versions.map(\.number) == [6, 5, 4, 3, 2, 1])
        #expect(model.isWorking)
        #expect(model.message == nil)
        await model.cancel(model.jobs[0])
        #expect(model.groups[0].versions.map(\.number) == [5, 4, 3, 2, 1])
        #expect(model.message?.key == "studio.captions.jobs.cancelled")
        await model.cancel(model.jobs[1])
        #expect(!model.isWorking)
    }

    /// One press is one id, also when it is sent twice; the next press has its own.
    @Test func aDroppedConnectionSendsTheSamePressOnce() async {
        let stub = CaptionsStub([])
        let model = model(stub)
        await stub.fail(.offline)
        await model.transcribe(language: "ar")
        await model.transcribe(language: "ar")
        let requests = await stub.requests
        #expect(requests.count == 3)
        #expect(requests[0] == requests[1])
        #expect(requests[1] != requests[2])
        #expect(model.message == nil)
        await stub.fail(.offline, .offline)
        await model.transcribe(language: "ar")
        #expect(await stub.requests.count == 5)
        #expect(model.message?.key == "studio.error.offline")
    }

    @Test func translatingStartsFromThePickedVersion() async {
        let model = model()
        await model.refresh()
        #expect(model.canTranslate)
        #expect(model.defaultSource?.number == 3, "the published version of the video's language")
        #expect(model.translationSources.allSatisfy { $0.kind != .translate }, "a translation is not translated again")
        #expect(!model.offersTranslation(of: model.groups[1].versions[0]))
        #expect(model.offersTranslation(of: model.groups[0].versions[0]))
        let newest = model.groups[0].versions[0]
        #expect(await model.translate(from: newest, into: ["en", "fr"]))
        #expect(model.groups.map(\.language) == ["ar", "en", "fr"])
        let english = model.groups[1].versions[0]
        #expect(english.number == 3)
        #expect(english.state == .inProgress)
        #expect(CaptionWords.step(model.job(of: english), L10n(.en)).contains("Translating"))
        #expect(visible(CaptionWords.source(english, L10n(.en))) == "From Version 4 · Arabic")
        #expect(visible(CaptionWords.source(english, L10n(.ar))) == "من النسخة ٤، العربية")
    }

    /// In words: "٩/٢" can be read either way round.
    @Test func howFarARunIsIsSaidInWords() {
        func step(_ status: CaptionJob.Status, _ language: AppLanguage) -> String? {
            visible(
                CaptionWords.step(
                    CaptionJob(id: "job", language: "ar", status: status, progress: .init(done: 2, total: 9)), L10n(language)))
        }
        #expect(step(.transcribing, .en) == "Transcribing: 2 of 9")
        #expect(step(.translating, .en) == "Translating: 2 of 9")
        #expect(step(.transcribing, .ar) == "جارٍ التفريغ: ٢ من ٩")
        #expect(step(.translating, .ar) == "جارٍ الترجمة: ٢ من ٩")
    }

    @Test func whatViewersSeeIsSaidInWords() {
        let draft = CaptionVersion(id: "draft:ar", number: 0, language: "ar", kind: .device, published: true)
        let version = CaptionVersion(id: "cv_3", number: 3, language: "ar", kind: .device, published: true)
        let hidden = CaptionVersion(id: "cv_4", number: 4, language: "ar", kind: .device)
        func seen(_ version: CaptionVersion, _ language: AppLanguage) -> String? {
            visible(CaptionWords.viewersSee(CaptionLanguageGroup(language: "ar", versions: [version]), L10n(language)))
        }
        #expect(seen(version, .en) == "Viewers see Version 3")
        #expect(seen(hidden, .en) == "Viewers don't see captions in this language")
        #expect(visible(CaptionWords.titleWithLanguage(version, L10n(.en))) == "Arabic · Version 3")
        #expect(visible(CaptionWords.titleWithLanguage(version, L10n(.ar))) == "العربية، النسخة ٣")
        // Without the mark an Arabic line made of parts is laid out from the left.
        #expect(CaptionWords.titleWithLanguage(version, L10n(.ar)).hasPrefix("\u{200F}"))
        #expect(draft.isDraft)
        #expect(seen(draft, .en) == "Viewers see captions in this language")
        #expect(seen(draft, .ar) == "يرى المشاهدون ترجمة بهذه اللغة")
        let key = "studio.captions.quranPending"
        #expect(visible(DisplayFormat.counted(1, key, L10n(.en))) == "1 Quran suggestion to check")
        #expect(visible(DisplayFormat.counted(2, key, L10n(.en))) == "2 Quran suggestions to check")
        #expect(visible(DisplayFormat.counted(1, key, L10n(.ar))) == "اقتراح واحد من القرآن بحاجة إلى مراجعة")
        #expect(visible(DisplayFormat.counted(3, key, L10n(.ar))) == "٣ اقتراحات من القرآن بحاجة إلى مراجعة")
    }

    private func visible(_ text: String?) -> String? {
        text?.filter { !"\u{2066}\u{2067}\u{2068}\u{2069}\u{200F}\u{200E}".contains($0) }
    }

    @Test func theDefaultSourceIsTheNewestWhenNoneIsPublished() async {
        let stub = CaptionsStub([version(2, "en", kind: .translate, published: true), version(5), version(4)])
        let model = model(stub)
        await model.refresh()
        #expect(model.defaultSource?.id == "cv_ar5")
        #expect(!model.canTranslate, "the server says nothing about translating")
    }

    @Test func retryStartsTheSameRunAgainAsANewVersion() async {
        let failed = version(3, "fr", .failed, kind: .translate, from: "cv_ar2")
        let orphan = version(2, "fr", .failed, kind: .translate, from: "cv_gone")
        let device = version(3, "ar", .failed, kind: .device)
        let stub = CaptionsStub([failed, orphan, device, version(2)])
        let model = model(stub)
        await model.refresh()
        #expect(model.canRetry(failed))
        #expect(!model.canRetry(orphan))
        #expect(!model.canRetry(device))
        await model.retry(failed)
        let sent = await stub.translated
        #expect(sent.map(\.source) == ["cv_ar2"])
        #expect(sent.map(\.languages) == [["fr"]])
        await model.retry(version(9, state: .failed))
        #expect(await stub.jobs.map(\.language) == ["ar"])
    }

    @Test func languagesAreCountedNotVersions() {
        let choices = CaptionTranslationChoices(languages: ["en", "fr", "ur"], maxLanguages: 2, existing: ["en"])
        #expect(choices.canAdd("en", to: ["fr"]))
        #expect(choices.canAdd("ur", to: []))
        #expect(!choices.canAdd("ur", to: ["fr"]))
    }

    /// A job waiting for the site's caption budget says only "Waiting to start": no budget, no limit, no "tomorrow".
    @Test func waitingForTheSiteReadsLikeAQueuedJob() {
        #expect(CaptionWords.stepKey(.waitingBudget) == "studio.captions.jobs.step.queued")
        #expect(CaptionWords.stepKey(.waitingBudget) == CaptionWords.stepKey(.queued))
        #expect(L10n(.en)("studio.captions.jobs.step.queued") == "Waiting to start")
        #expect(L10n(.ar)("studio.captions.jobs.step.queued") == "في انتظار البدء")
    }

    /// Every count in a sentence has its own noun, in the web's words.
    @Test func captionMinutesAgreeWithTheirNumbers() {
        let marks = "\u{2066}\u{2067}\u{2068}\u{2069}\u{200F}\u{200E}"
        func visible(_ text: String?) -> String? { text?.filter { !marks.contains($0) } }
        func cost(_ needed: Double, of remaining: Double?, _ language: AppLanguage) -> String? {
            let minutes = CaptionMinutes(unlimited: remaining == nil, monthLimit: 60, remaining: remaining, minutesNeeded: needed)
            return visible(CaptionsPanel.costNote(minutes, L10n(language)))
        }
        #expect(cost(1, of: 2, .ar) == "يستهلك هذا دقيقة تفريغ واحدة من أصل دقيقتين متبقيتين لك.")
        #expect(cost(3, of: 11, .ar) == "يستهلك هذا ٣ دقائق تفريغ من أصل ١١ دقيقة متبقية لك.")
        #expect(cost(1, of: 1, .en) == "This uses 1 of your 1 remaining caption minute.")
        #expect(cost(17, of: 86, .en) == "This uses 17 of your 86 remaining caption minutes.")
        #expect(cost(1, of: nil, .en) == "This uses 1 caption minute. Your plan has no monthly limit.")
        #expect(cost(2, of: nil, .ar) == "يستهلك هذا دقيقتي تفريغ. ليس لخطتك حد شهري.")
        #expect(
            cost(3, of: 2, .ar)
                == "يستهلك هذا ٣ دقائق، والمتبقي لك دقيقتان، فتتجاوز رصيدك بدقيقة واحدة تُخصم من دقائق الشهر القادم.")
        #expect(
            cost(2, of: 1, .en)
                == "This uses 2 minutes and you have 1 left. You’ll go 1 minute over, and that comes off next month’s minutes.")
        #expect(L10n(.en).minutes(1, .extra) == "+1 extra minute")
        #expect(visible(L10n(.ar).minutes(3, .over)) == "بـ ٣ دقائق")
        for phrase in CaptionMinutesPhrase.allCases {
            for language in AppLanguage.allCases {
                for count in [0, 1, 2, 3, 11, 100] {
                    #expect(!L10n(language).minutes(Double(count), phrase).contains("⟦"), "\(phrase) \(count)")
                }
            }
        }
    }

    /// Publishing one takes the place of the other, which stays; the published one is unpublished before it is deleted.
    @Test func publishUnpublishAndDelete() async {
        let model = model()
        await model.refresh()
        await model.publish(model.groups[0].versions[0])
        #expect(model.groups[0].versions.filter(\.published).map(\.number) == [4])
        #expect(model.groups[0].versions.count == 4)
        #expect(model.message?.key == "studio.captions.published")
        await model.delete(model.groups[0].versions[0])
        #expect(model.message?.key == "studio.error.captions.published")
        await model.unpublish(model.groups[0].versions[0])
        #expect(model.groups[0].published == nil)
        #expect(model.message?.key == "studio.captions.unpublished")
        await model.delete(model.groups[0].versions[0])
        #expect(model.groups[0].versions.map(\.number) == [3, 2, 1])
        #expect(model.groups[1].published?.number == 1, "other languages stay as they are")
    }

    @Test func aVersionDownloadsUnderItsOwnName() async {
        let model = model()
        await model.refresh()
        await model.download(model.groups[0].versions[0], as: .srt)
        #expect(model.export?.name == "captions-ar-v4")
        #expect(model.export?.format == .srt)
        #expect(model.export?.file.data.isEmpty == false)
    }

    @Test func aTranscriptMadeHereIsANewVersion() async {
        let model = model()
        await model.refresh()
        let transcript = OnDeviceTranscript(
            segments: [TranscriptSegment(startMs: 0, endMs: 1000, text: "x")], engine: TranscriptEngine(model: "base"),
            requestID: UUID())
        #expect(await model.submit(transcript, language: "ar"))
        #expect(await model.submit(transcript, language: "ar"))
        #expect(model.groups[0].versions.map(\.number) == [5, 4, 3, 2, 1], "the same transcript sent twice is one version")
        #expect(model.groups[0].versions[0].kind == .device)
    }

    /// Transcribed once: sending again after a failure sends the same transcript with the same id.
    @Test func sendingAgainKeepsTheTranscriptAndItsID() async throws {
        let stub = CaptionsStub([])
        let captions = model(stub)
        let device = OnDeviceTranscriptionModel(engine: SpeechStub())
        device.loadModels()
        device.media = URL(fileURLWithPath: "/dev/null")
        await stub.fail(.http(status: 500))
        device.transcribe(language: "ar", captions: captions)
        for _ in 0..<400 where device.phase != .failed("studio.captions.onDevice.sendFailed") {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(device.phase == .failed("studio.captions.onDevice.sendFailed"))
        await device.send(to: captions)
        #expect(device.phase == .done)
        let sent = await stub.sent
        #expect(sent.count == 2)
        #expect(sent[0] == sent[1])
    }

    @Test func errorsBecomeCaptionMessages() {
        #expect(CaptionsModel.message(for: CoreError.conflict("claim_pending"))?.key == "studio.error.captions.pending")
        #expect(
            CaptionsModel.message(for: CoreError.conflict("version_published"))?.key == "studio.error.captions.published")
        for code in ["version_in_progress", "version_not_ready"] {
            #expect(CaptionsModel.message(for: CoreError.conflict(code))?.key == "studio.error.captions.notReady")
        }
        #expect(CaptionsModel.message(for: CoreError.invalid("draft_empty"))?.key == "studio.error.captions.empty")
        #expect(CaptionsModel.message(for: CoreError.notFound)?.key == "studio.error.captions.gone")
        #expect(CaptionsModel.message(for: CoreError.http(status: 402))?.key == "studio.error.captions.minutes")
        #expect(CaptionsModel.message(for: CoreError.offline)?.key == "studio.error.offline")
    }
}

private struct SpeechStub: OnDeviceTranscribing {
    var isAvailable: Bool { true }
    func models() throws -> [TranscriptionModel] { [TranscriptionModel(id: "base", installed: true, sizeBytes: 1)] }
    func download(model: String, progress: @escaping @Sendable (Double) -> Void) async throws {}
    func deleteModel(_ id: String) throws {}
    func transcribe(
        model: String, media: URL, language: String?, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [TranscriptSegment] { [TranscriptSegment(startMs: 0, endMs: 900, text: "x")] }
}

@MainActor
struct CaptionEditorModelTests {
    /// Version 3 of the fixture's Arabic captions: published, edited twice.
    private func published(_ services: StudioServices) async throws -> CaptionVersion {
        let list = try await services.captions.captionVersions(videoID: "v", channelID: nil)
        return try #require(list.versions.first { $0.language == "ar" && $0.published })
    }

    private func editor() async throws -> CaptionEditorModel {
        let services = StudioServices.fixtures(signedIn: true)
        let model = CaptionEditorModel(
            videoID: "fixture-content-1", channelID: "fixture-channel", version: try await published(services),
            services: services)
        await model.load()
        return model
    }

    @Test func typingInOneFieldIsOneUndoStep() async throws {
        let model = try await editor()
        let start = Date()
        model.setText("بسم", cue: 0, segment: 0, now: start)
        model.setText("بسم الله", cue: 0, segment: 0, now: start.addingTimeInterval(0.5))
        #expect(model.save == .unsaved)
        model.undo()
        #expect(model.cues[0].segments == [.speech("بسم الله، نبدأ اليوم بتفسير سورة الكهف.")])
        #expect(!model.canUndo)
        model.redo()
        #expect(model.cues[0].segments == [.speech("بسم الله")])
    }

    @Test func splitMergeNudgeAndDeleteGoThroughCueEditing() async throws {
        let model = try await editor()
        model.selection = "c1"
        model.split(at: 8, segment: 0)
        #expect(model.cues.count == 5)
        model.mergeWithNext()
        #expect(model.cues.count == 4)
        model.selection = "c2"
        model.nudge(.start, by: 100)
        #expect(model.cues[1].startMs == 3_300)
        model.deleteSelected()
        #expect(model.cues.count == 3)
        #expect(model.selection == "c3")
    }

    @Test func savingBumpsTheVersionAndPublishingUsesTheSavedOne() async throws {
        let model = try await editor()
        model.setText("نص جديد", cue: 0, segment: 0)
        #expect(await model.saveNow())
        #expect(model.version?.revision == 4)
        #expect(model.version?.editedSincePublishing == true, "viewers still see it as it was")
        #expect(model.save == .saved)
        #expect(await model.publish())
        #expect(model.version?.publishedRevision == 4)
        let others = try await model.services.captions.captionVersions(videoID: "v", channelID: nil).versions
        #expect(others.filter { $0.id != model.opened.id }.allSatisfy { $0.revision < 3 }, "no other version changed")
    }

    @Test func aChangedDraftIsAConflict() async throws {
        let services = StudioServices.fixtures(signedIn: true)
        let version = try await published(services)
        let first = CaptionEditorModel(
            videoID: "v", channelID: "fixture-channel", version: version, services: services)
        let second = CaptionEditorModel(
            videoID: "v", channelID: "fixture-channel", version: version, services: services)
        await first.load()
        await second.load()
        first.setText("a", cue: 0, segment: 0)
        second.setText("b", cue: 0, segment: 0)
        #expect(await first.saveNow())
        #expect(!(await second.saveNow()))
        #expect(second.save == .conflict)
    }
}
