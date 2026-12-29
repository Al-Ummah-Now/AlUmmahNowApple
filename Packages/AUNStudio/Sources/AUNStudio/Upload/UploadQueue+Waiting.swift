import AUNCoreBridge
import Foundation

/// Why an upload stands still without being stopped. It goes on by itself.
enum UploadWait: Hashable, Sendable {
    case internet, server, signIn
}

/// The upload gave the line to one that was there before it.
struct UploadGivesWay: Error {}

extension UploadQueue {
    /// Nil for what waiting cannot mend: a refusal, a video or a file that is gone, a mistake of the app.
    static func wait(for error: any Error) -> UploadWait? {
        if error is UploadStalled { return .internet }
        if let error = error as? URLError {
            let final: [URLError.Code] = [.badURL, .unsupportedURL, .appTransportSecurityRequiresSecureConnection]
            return final.contains(error.code) ? nil : .internet
        }
        // The only 409 of these requests that ends by itself. The bytes have their own (`sendBytes`), as `http(409)`.
        if (error as? CoreError)?.refusal?.code == Refusal.jobInProgress { return .server }
        return switch error as? CoreError {
        case .offline: .internet
        case .signInRequired: .signIn
        case .http(let status): status >= 500 || [408, 409, 423, 425, 429].contains(status) ? .server : nil
        case .decoding: .server
        case .upload(let what): ["untrusted Location", "invalid metadata key"].contains(what) ? nil : .server
        default: nil
        }
    }

    /// Stands still, longer each time, until the pause is over, the network is back or the app is opened.
    func rest(_ id: UUID, _ reason: UploadWait) async throws {
        let tries = line.tries[id, default: 0]
        line.tries[id] = tries + 1
        // Nothing is said of what the next try, a second later, mends: a short break, a server that lost its place, a token
        // that ended on the way (the next try has a new one).
        if line.isOffline || tries > (reason == .signIn ? 1 : 0) {
            line.setWait(id, line.isOffline ? .internet : reason)
            if reason == .signIn, tries == 2, let job = job(id) { notices?.needsSignIn(job) }
        }
        update(id) { $0.inFlight = 0 }
        let seconds = line.timing.pause(after: tries, unreached: reason == .internet && !line.isAway) * .random(in: 0.8...1)
        let nap = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
        line.naps[id] = nap
        if seconds > line.timing.longPause, !line.isOffline, line.longRests.count < maxParallel {
            line.longRests.insert(id)
            kick()
        }
        await withTaskCancellationHandler {
            await nap.value
        } onCancel: {
            nap.cancel()
        }
        line.naps[id] = nil
        line.longRests.remove(id)
        try checkHeld(id)
    }

    /// Every pause ends now, and begins small again.
    func goOn() {
        line.tries = [:]
        for nap in line.naps.values { nap.cancel() }
        kick()
    }

    // MARK: What happens around the queue

    func networkChanged(isOnline: Bool, sameLine: Bool) {
        let wasOffline = line.isOffline
        line.isOffline = !isOnline
        guard isOnline else {
            line.broke(quiet: false)
            for id in tasks.keys { line.setWait(id, .internet) }
            return
        }
        if !sameLine { line.pace.lineChanged() }
        guard wasOffline || !sameLine else { return }
        // A piece on a line that is gone may not know it for minutes.
        for id in line.sending.keys { swapPiece(of: id) }
        goOn()
    }

    /// The app is about to leave the screen. A piece that starts now is sent at once; one that starts later, while the app
    /// is away, waits until iOS finds the time right. The one on its way ends with the app's own connection, so it makes
    /// place for a larger one that iOS sends. A last piece is let finish in the half minute iOS gives.
    func appLeaves() {
        line.isAway = true
        line.forgetSince()
        for (id, piece) in line.sending {
            guard let job = job(id), piece.offset + piece.size < job.fileSize else { continue }
            swapPiece(of: id)
        }
        notices?.plan(for: jobs)
    }

    /// Cuts the piece on its way; the upload goes on at once from what the server has.
    private func swapPiece(of id: UUID) {
        guard let piece = line.sending[id] else { return }
        line.swapping.insert(id)
        piece.task.cancel()
    }

    func appReturns() {
        line.isAway = false
        line.forgetSince()
        goOn()
        askFinishByOfResting()
    }

    /// iOS woke the app because a piece is done.
    public func wokenByUploads(inBackground: Bool) {
        if inBackground { line.isAway = true }
        kick()
    }

    // MARK: Turns

    /// How many more uploads may start: one at a time on a slow line, and until the line has shown what it is.
    var freeTurns: Int {
        let most = line.pace.isSlow == false ? maxParallel : 1
        return most - tasks.keys.filter { !line.longRests.contains($0) }.count
    }

    /// Between two pieces: on a slow line the upload that came first goes alone.
    func checkTurn(_ id: UUID) throws {
        guard line.pace.isSlow == true, let mine = jobs.firstIndex(where: { $0.id == id }) else { return }
        let isBehind = jobs[..<mine].contains {
            tasks[$0.id] != nil && !line.longRests.contains($0.id) && $0.state == .uploading
        }
        if isBehind { throw UploadGivesWay() }
    }
}
