import AUNCoreBridge
import AUNDesign
import Foundation

extension UploadQueue {
    /// The publish time, when the batch is scheduled (once). A time that passed while the upload waited is not made up for:
    /// the video stays private, and the row asks for a new one.
    func publish(_ id: UUID, videoID: String?) async throws {
        guard let job = job(id), let videoID, let date = job.scheduleDate, !job.scheduled, !job.needsPublishTime else { return }
        try checkHeld(id)
        do {
            try await studio.schedule(
                videoID: videoID, at: date, timeZone: .current, channelID: job.channelID, accountID: job.accountID)
        } catch let error as CoreError where Refusal.publishIsSet.contains(error.refusal?.code ?? "") {
            // An earlier try arrived and its answer did not, or it was set on the website: what is there now stays.
            AUNLog.studio.info("Upload \(id, privacy: .public): its publishing is set already: \(error)")
        } catch let error as CoreError where error.refusal?.code == Refusal.badPublishTime {
            guard Self.isTooEarly(date) else { throw CoreError.invalid(Refusal.badPublishTime) }
            AUNLog.studio.info("Upload \(id, privacy: .public): its publish time has passed")
            update(id) { $0.timePassed = true }
            return
        }
        update(id) { $0.scheduled = true }
    }

    /// Why the server did not take a date: it has passed or is too close, or it is more than a year ahead. The server's
    /// clock decided, so this one only tells the two apart and may be weeks off.
    static func isTooEarly(_ date: Date, at now: Date = Date()) -> Bool { date < now.addingTimeInterval(330 * 86_400) }

    /// The new publish time for an uploaded video whose first one passed. Returns the text for what went wrong, if anything.
    func choosePublishTime(_ date: Date, for id: UUID, _ l10n: L10n) async -> String? {
        guard let job = job(id), job.needsPublishTime, let videoID = job.videoID, !heldAccounts.contains(job.accountID) else {
            return nil
        }
        do {
            try await studio.schedule(
                videoID: videoID, at: date, timeZone: .current, channelID: job.channelID, accountID: job.accountID)
            update(id) { $0.publishAt = date }
        } catch let error as CoreError where Refusal.publishIsSet.contains(error.refusal?.code ?? "") {
            // Set on the website meanwhile, to a time that is not known here.
            update(id) { $0.settings.scheduleAt = nil }
        } catch let error as CoreError where error.refusal?.code == Refusal.badPublishTime {
            guard Self.isTooEarly(date) else { return l10n("studio.upload.error.invalid") }
            return l10n(
                "studio.upload.problem.scheduleSoon", DisplayFormat.count(Int(UploadComposer.minimumLead / 60), l10n.language))
        } catch {
            AUNLog.studio.error("Choosing a publish time failed: \(error)")
            return StudioFailure.message(error).map { l10n($0.key) }
        }
        update(id) {
            $0.timePassed = nil
            $0.scheduled = true
        }
        notices?.forget(id)
        return nil
    }
}
