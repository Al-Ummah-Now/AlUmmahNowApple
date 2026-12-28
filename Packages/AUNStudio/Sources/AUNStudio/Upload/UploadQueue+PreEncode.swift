import AUNCoreBridge
import Foundation

extension UploadQueue {
    // MARK: Pre-encoded renditions (D11)

    /// Starts encoding the file's renditions alongside its upload, once per file.
    func startPreEncode(_ id: UUID, ticket: UploadTicket, file: URL) {
        // While uploads are paused no encode begins (an upload that runs on finishes without one; the server encodes)
        guard let preEncoder, let job = job(id), job.settings.preEncode, job.preEncode == nil, !job.completed,
            preEncodeTasks[id] == nil, uploadHold(for: job.accountID) == .off || letGo.contains(id)
        else { return }
        update(id) {
            $0.preEncode = .running
            $0.preEncodeFraction = 0
            $0.preEncodeRung = nil
        }
        let channelID = job.channelID
        let encoder = encoderName
        preEncodeTasks[id] = Task { [weak self] in
            let outcome = await preEncoder.run(
                source: file, videoID: ticket.videoID, channelID: channelID, encoder: encoder
            ) { [weak self] status in
                await self?.update(id, save: false) {
                    $0.preEncodeFraction = status.fraction
                    if case .encoding(let rung, _, _) = status.phase { $0.preEncodeRung = rung }
                    if status.phase == .uploading { $0.preEncodeRung = nil }
                }
            }
            self?.finishPreEncode(id, outcome)
        }
    }

    func finishPreEncode(_ id: UUID, _ outcome: RenditionUploader.Outcome) {
        preEncodeTasks[id] = nil
        if outcome == .cancelled, let job = job(id), Self.isHeld(job) {
            // Stopped by "Pause everything now": it begins again, from the start, when uploads are resumed
            update(id) {
                $0.preEncode = nil
                $0.preEncodeFraction = nil
                $0.preEncodeRung = nil
            }
            return
        }
        update(id) {
            $0.preEncode = Self.preEncodeState(outcome)
            $0.preEncodeRung = nil
            if outcome == .ready { $0.preEncodeFraction = 1 }
        }
    }

    static func preEncodeState(_ outcome: RenditionUploader.Outcome) -> UploadJob.PreEncodeState {
        switch outcome {
        case .ready: .ready
        case .tooLate, .cancelled: .skipped
        case .failed: .failed
        }
    }

    /// Waits for a running pre-encode; cancelling the upload cancels it too.
    func waitForPreEncode(_ id: UUID) async {
        guard let task = preEncodeTasks[id] else { return }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func stopPreEncode(_ id: UUID) async {
        preEncodeTasks[id]?.cancel()
        await waitForPreEncode(id)
    }

    /// Stops pre-encoding a file; its upload continues at once and the server encodes it.
    public func skipPreEncode(_ id: UUID) {
        preEncodeTasks[id]?.cancel()
    }
}
