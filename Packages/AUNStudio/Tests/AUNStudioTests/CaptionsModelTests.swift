import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

@MainActor
struct CaptionsModelTests {
    private func model() -> CaptionsModel {
        let model = CaptionsModel(videoID: "fixture-content-1", channelID: "fixture-channel", services: .fixtures(signedIn: true))
        model.pause = { _ in }
        return model
    }

    @Test func refreshLoadsDraftsAndMinutes() async {
        let model = model()
        await model.refresh()
        #expect(model.load == .loaded)
        #expect(model.list.drafts.map(\.language) == ["ar", "en"])
        #expect(model.list.drafts.first?.origin == .onDevice)
        #expect(model.minutes?.remaining == 216)
        #expect(!model.isWorking)
    }

    @Test func transcribingStartsAJobAndPollingFollowsIt() async {
        let model = model()
        await model.refresh()
        await model.transcribe(language: "ur")
        #expect(model.jobs.first?.language == "ur")
        #expect(model.isWorking)
        await model.cancel(model.jobs[0])
        #expect(!model.isWorking)
        #expect(model.message?.key == "studio.captions.jobs.cancelled")
    }

    /// A job waiting for the site's caption budget says only "Waiting to start": no budget, no limit, no "tomorrow".
    @Test func waitingForTheSiteReadsLikeAQueuedJob() {
        #expect(CaptionsPanel.stepKey(.waitingBudget) == "studio.captions.jobs.step.queued")
        #expect(CaptionsPanel.stepKey(.waitingBudget) == CaptionsPanel.stepKey(.queued))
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

    @Test func publishAndDelete() async {
        let model = model()
        await model.refresh()
        let arabic = model.list.drafts[0]
        await model.publish(arabic)
        #expect(model.list.drafts[0].isPublished)
        #expect(model.message?.key == "studio.captions.published")
        await model.delete(model.list.drafts[0])
        #expect(model.list.drafts.map(\.language) == ["en"])
    }

    @Test func onDeviceTranscriptIsSent() async {
        let model = model()
        let result = await model.submit(
            OnDeviceTranscript(
                segments: [TranscriptSegment(startMs: 0, endMs: 1000, text: "x")], engine: TranscriptEngine(model: "base")),
            language: "ar")
        #expect(result == .sent)
    }

    @Test func errorsBecomeCaptionMessages() {
        #expect(CaptionsModel.message(for: CoreError.conflict("claim_pending"))?.key == "studio.error.captions.pending")
        #expect(CaptionsModel.message(for: CoreError.http(status: 402))?.key == "studio.error.captions.minutes")
        #expect(CaptionsModel.message(for: CoreError.offline)?.key == "studio.error.offline")
    }
}

@MainActor
struct CaptionEditorModelTests {
    private func editor() async -> CaptionEditorModel {
        let model = CaptionEditorModel(
            videoID: "fixture-content-1", channelID: "fixture-channel", language: "ar", services: .fixtures(signedIn: true))
        await model.load()
        return model
    }

    @Test func typingInOneFieldIsOneUndoStep() async {
        let model = await editor()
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

    @Test func splitMergeNudgeAndDeleteGoThroughCueEditing() async {
        let model = await editor()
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

    @Test func savingBumpsTheVersionAndPublishingUsesTheSavedOne() async {
        let model = await editor()
        model.setText("نص جديد", cue: 0, segment: 0)
        #expect(await model.saveNow())
        #expect(model.summary?.version == 4)
        #expect(model.save == .saved)
        #expect(await model.publish())
        #expect(model.summary?.publishedVersion == 4)
    }

    @Test func aChangedDraftIsAConflict() async {
        let services = StudioServices.fixtures(signedIn: true)
        let first = CaptionEditorModel(
            videoID: "v", channelID: "fixture-channel", language: "ar", services: services)
        let second = CaptionEditorModel(
            videoID: "v", channelID: "fixture-channel", language: "ar", services: services)
        await first.load()
        await second.load()
        first.setText("a", cue: 0, segment: 0)
        second.setText("b", cue: 0, segment: 0)
        #expect(await first.saveNow())
        #expect(!(await second.saveNow()))
        #expect(second.save == .conflict)
    }
}
