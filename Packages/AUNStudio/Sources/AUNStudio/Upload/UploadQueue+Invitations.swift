import AUNCoreBridge
import AUNDesign
import Foundation

extension UploadQueue {
    /// Invites the channels picked on the form, once the video exists. The upload is done whatever comes of it: the row
    /// says what did not work and offers it again.
    func inviteCollaborators(_ id: UUID, videoID: String?) async {
        guard let job = job(id), let videoID, job.reuploadVideoID == nil, !job.settings.collaborators.isEmpty,
            job.invitations == nil, let service = studio as? any CollaborationsServicing
        else { return }
        let picked = job.settings.collaborators
        let wanted = picked.map { CollaboratorChange(channelId: $0.channel.id, analytics: $0.analytics) }
        // A video that has just arrived may not be in the server's index yet.
        for attempt in 0..<Self.invitationAttempts {
            do {
                if attempt > 0 { try await Task.sleep(for: invitationDelay * attempt) }
                let list = try await service.collaborators(of: .video(videoID), accountID: job.accountID)
                let answer = try await service.saveCollaborators(
                    wanted, revision: list.revision, of: .video(videoID), accountID: job.accountID)
                let refused = Set((answer.refused ?? []).map(\.channelId))
                update(id) {
                    $0.invitations = .sent(refused: picked.map(\.channel).filter { refused.contains($0.id) })
                }
                return
            } catch is CancellationError {
                break
            } catch {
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
        await inviteCollaborators(id, videoID: job.videoID)
    }
}
