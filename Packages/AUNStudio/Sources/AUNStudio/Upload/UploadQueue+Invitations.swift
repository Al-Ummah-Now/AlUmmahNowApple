import AUNCoreBridge
import AUNDesign
import Foundation

extension UploadQueue {
    /// Invites the channels picked on the form, once the video exists. The upload is done whatever comes of it: the row
    /// says what did not work and offers it again. A save replaces the whole list, so the channels on it by then stay as
    /// they are: named on the website meanwhile, or invited by a try whose answer was lost. A channel that was asked once is
    /// not asked again, whatever it answered. Throws what the upload waits through, and when it is stopped: the next run
    /// asks again.
    func inviteCollaborators(_ id: UUID, videoID: String?) async throws {
        guard let job = job(id), let videoID, job.reuploadVideoID == nil, !job.settings.collaborators.isEmpty,
            job.invitations == nil, let service = studio as? any CollaborationsServicing
        else { return }
        let picked = job.settings.collaborators
        // A video that has just arrived may not be in the server's index yet.
        for attempt in 0..<Self.invitationAttempts {
            do {
                if attempt > 0 { try await Task.sleep(for: invitationDelay * attempt) }
                try checkHeld(id)
                let list = try await service.collaborators(of: .video(videoID), accountID: job.accountID)
                let open = list.collaborators.filter(\.state.isOpen)
                    .map { CollaboratorChange(channelId: $0.channel.id, analytics: $0.analytics) }
                let asked = Set(list.collaborators.map(\.channel.id))
                let missing = picked.filter { !asked.contains($0.channel.id) }
                    .map { CollaboratorChange(channelId: $0.channel.id, analytics: $0.analytics) }
                guard !missing.isEmpty else {
                    update(id) { $0.invitations = .sent(refused: []) }
                    return
                }
                let answer = try await service.saveCollaborators(
                    open + missing, revision: list.revision, of: .video(videoID), accountID: job.accountID)
                let refused = Set((answer.refused ?? []).map(\.channelId))
                update(id) {
                    $0.invitations = .sent(refused: picked.map(\.channel).filter { refused.contains($0.id) })
                }
                return
            } catch {
                if Task.isCancelled || error is CancellationError || error as? CoreError == .cancelled {
                    throw CancellationError()
                }
                // The upload rests like any other and comes back here; its bytes are not sent again.
                if [.internet, .signIn].contains(Self.wait(for: error)) { throw error }
                AUNLog.studio.error("Inviting channels to an uploaded video failed: \(error)")
                let code = (error as? CoreError)?.refusal?.code
                if code != nil, code != "service_unavailable", code != Refusal.collaborationChangedElsewhere { break }
            }
        }
        update(id) { $0.invitations = .failed }
    }

    /// Asks again after `failed`.
    public func inviteAgain(_ id: UUID) async {
        guard let job = job(id), job.invitations == .failed, !heldAccounts.contains(job.accountID) else { return }
        update(id) { $0.invitations = nil }
        do {
            try await inviteCollaborators(id, videoID: job.videoID)
        } catch {
            AUNLog.studio.error("Inviting channels again failed: \(error)")
            update(id) { $0.invitations = .failed }
        }
    }
}
