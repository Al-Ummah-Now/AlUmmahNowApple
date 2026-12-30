import AUNCoreBridge
import Foundation

/// What became of an uploaded video.
enum UploadOutcome: Hashable, Sendable { case ready, failed, deleted }

struct UploadedVideos {
    /// By upload; one that is not here is still being processed.
    var outcomes: [UUID: UploadOutcome] = [:]
    /// Goes up when an upload is done and when its video's processing ended: pages that show videos are out of date.
    var changes = 0
    /// When each was last asked about, so that all get their turn.
    var askedInRound: [UUID: Int] = [:]
    var round = 0
}

/// An uploaded video is followed until it is processed, and its row opens its editor.
extension UploadQueue {
    /// So many videos are asked about in one go; the others in the next one.
    static let askedAtOnce = 10

    var outcomes: [UUID: UploadOutcome] {
        get { uploaded.outcomes }
        set { uploaded.outcomes = newValue }
    }
    var videoChanges: Int {
        get { uploaded.changes }
        set { uploaded.changes = newValue }
    }

    /// A video of this account's finished uploads is still being processed.
    func isProcessing(of accountID: String?) -> Bool {
        jobs.contains { isFollowed($0, by: accountID) && outcomes[$0.id] == nil }
    }

    /// Asks how the uploaded videos are doing. One that failed or was deleted is asked about too: both can be undone.
    func askOutcomes(of accountID: String?) async {
        uploaded.round += 1
        let round = uploaded.round
        let due = jobs.filter { isFollowed($0, by: accountID) && outcomes[$0.id] != .ready }
            .sorted { (uploaded.askedInRound[$0.id] ?? 0) < (uploaded.askedInRound[$1.id] ?? 0) }
        for job in due.prefix(Self.askedAtOnce) {
            uploaded.askedInRound[job.id] = round
            do {
                try await ask(job)
            } catch {
                // The rows stay as they are until the next time.
                AUNLog.studio.info("An uploaded video could not be asked about: \(error)")
                return
            }
        }
    }

    /// Asks about one video; nil while it is being processed.
    @discardableResult
    func ask(_ job: UploadJob) async throws -> UploadOutcome? {
        guard let videoID = job.videoID else { return nil }
        let outcome: UploadOutcome?
        do {
            switch try await studio.video(videoID, accountID: job.accountID).uploadStatus {
            case "ready": outcome = .ready
            case "failed": outcome = .failed
            default: outcome = nil
            }
        } catch CoreError.notFound {
            outcome = .deleted
        }
        try Task.checkCancellation()
        // Taken off the list meanwhile.
        guard self.job(job.id)?.state == .done else { return outcome }
        if outcomes[job.id] != outcome {
            outcomes[job.id] = outcome
            videoChanges += 1
        }
        return outcome
    }

    /// Its video is there, and this person may edit the videos of its channel.
    func offersEdit(_ job: UploadJob, in channels: [StudioChannel]) -> Bool {
        job.state == .done && job.videoID != nil && outcomes[job.id] != .deleted
            && channels.first { $0.id == job.channelID }?.can("video.edit") == true
    }

    private func isFollowed(_ job: UploadJob, by accountID: String?) -> Bool {
        #if DEBUG
            // The rows of a review picture stand still.
            if ShownUploads.fromLaunchArguments != nil { return false }
        #endif
        return job.state == .done && job.videoID != nil && job.accountID == accountID
    }
}
