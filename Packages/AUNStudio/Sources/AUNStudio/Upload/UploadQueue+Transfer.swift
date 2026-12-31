import AUNCoreBridge
import Foundation

/// A piece on its way, so that leaving the app can swap it for a bigger one.
struct UploadPiece: Sendable {
    var offset: Int64
    var size: Int64
    var task: Task<Int64, any Error>
}

/// A piece that did not arrive whole: what the server has next says whether it keeps such pieces.
struct UploadCut: Sendable {
    var offset: Int64
    var size: Int64
    /// What had left this device.
    var sent: Int64
    var away: Bool
    /// Cut by the app itself, so it says nothing about the line.
    var swapped: Bool
}

extension UploadQueue {
    private static let keepsKey = "AUNStudioServerKeepsPieces"

    /// Whether the server was seen to keep the bytes of a piece that was cut.
    var serverKeepsPieces: Bool { defaults.bool(forKey: Self.keepsKey) }

    /// Which file each upload on the server is of.
    var files: UploadFileMemory { UploadFileMemory(defaults: defaults) }

    /// The TUS upload URL and how much the server has: the saved upload, the reused one, or a new one.
    private func locate(_ id: UUID, endpoint: URL, headers: [String: String], canRefresh: Bool = true) async throws -> (
        URL, Int64
    ) {
        guard let job = job(id), let ticket = job.ticket else { throw CancellationError() }
        if job.asksSession != true {
            // The server found the video of an initiate by this file's own fingerprint.
            let isFound = job.reuploadVideoID == nil
            guard let known = try job.uploadURL ?? earlierUpload(ticket, of: job, at: endpoint, isFound: isFound) else {
                return try await create(id, endpoint: endpoint, headers: headers, canRefresh: canRefresh)
            }
            if let offset = try await offset(of: known, headers: headers) {
                files.keep(job.uploadedFile, of: known.lastPathComponent, account: job.accountID)
                return (known, offset)
            }
            try checkHeld(id)
        }
        // The session ended, or the server closed the upload: ask for a new session. Its upload may still be there.
        if let again = try await reopen(id, videoID: ticket.videoID, endpoint: endpoint),
            let offset = try await offset(of: again, headers: headers)
        {
            files.keep(job.uploadedFile, of: again.lastPathComponent, account: job.accountID)
            return (again, offset)
        }
        return try await create(id, endpoint: endpoint, headers: headers, canRefresh: canRefresh)
    }

    /// Where the upload is. A sleeping app is only woken for a piece on its way, so without internet one is handed to iOS
    /// all the same, at the place known last: iOS waits for the network, and the server refuses a wrong place.
    private func place(_ id: UUID, endpoint: URL, headers: [String: String]) async throws -> (URL, Int64) {
        do {
            return try await locate(id, endpoint: endpoint, headers: headers)
        } catch {
            guard line.isAway, Self.wait(for: error) == .internet, !Task.isCancelled, let job = job(id),
                job.asksSession != true, let url = job.uploadURL, job.offset < job.fileSize
            else { throw error }
            return (url, job.offset)
        }
    }

    /// The upload the server still has, when it is of this same file: the bytes of two files never go into one upload.
    private func earlierUpload(_ ticket: UploadTicket, of job: UploadJob, at endpoint: URL, isFound: Bool) throws -> URL? {
        guard job.startsOver != true, let id = ticket.tusUploadID else { return nil }
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.invalid("tusUploadId") }
        guard Self.isSame(job.uploadedFile, as: ticket, kept: files.file(of: id), isFound: isFound) else {
            update(job.id) { $0.startsOver = true }
            return nil
        }
        return endpoint.appending(path: id)
    }

    /// The website's rule (`same-upload.ts`): the size, then the content where both hashes are known, else the name. What
    /// the server says comes before what this device `kept`. Nothing known is not the same, unless the server found the
    /// upload by this file's fingerprint and keeps no names.
    static func isSame(_ file: UploadedFile, as ticket: UploadTicket, kept: UploadedFile?, isFound: Bool) -> Bool {
        guard [ticket.tusUploadFileSize, kept?.size].allSatisfy({ $0 == nil || $0 == file.size }) else { return false }
        if let hash = file.hash, let known = ticket.tusUploadFileHash ?? kept?.hash { return hash == known }
        let isNamed = ticket.tusUploadFileName != nil || ticket.tusUploadFileHash != nil
        return isFound && !isNamed || (ticket.tusUploadFileName ?? kept?.name) == file.name
    }

    /// What the server has, or nil when it does not know the upload.
    private func offset(of url: URL, headers: [String: String]) async throws -> Int64? {
        let transfer = self.transfer
        do {
            return try await guardedByStall(limit: stallLimit) { try await transfer.offset(of: url, headers: headers) }
        } catch CoreError.notFound {
            return nil
        } catch let error as UploadStalled {
            transfer.leaveConnections()
            throw error
        }
    }

    /// Asks for a new session. Returns where the upload goes on, or nil when it needs a new one.
    private func reopen(_ id: UUID, videoID: String, endpoint: URL) async throws -> URL? {
        guard let job = job(id) else { throw CancellationError() }
        let fresh = try await studio.resumeUpload(videoID: videoID, channelID: job.channelID, accountID: job.accountID)
        update(id) {
            $0.ticket = fresh
            $0.asksSession = nil
            $0.uploadURL = nil
        }
        setFinishBy(id, fresh.finishBy)
        // The upload this job had all along is its own; one the server names besides has to be of the same file.
        let own = job.uploadURL.flatMap { $0.lastPathComponent == fresh.tusUploadID ? $0 : nil }
        let again = try own ?? earlierUpload(fresh, of: job, at: endpoint, isFound: false)
        update(id) { $0.uploadURL = again }
        return again
    }

    private func create(_ id: UUID, endpoint: URL, headers: [String: String], canRefresh: Bool) async throws -> (URL, Int64) {
        guard let job = job(id), let ticket = job.ticket else { throw CancellationError() }
        let transfer = self.transfer
        let size = job.fileSize
        var metadata = [
            "tusSessionId": ticket.tusSessionID, "videoId": ticket.videoID, "filename": job.sentName,
            "filetype": job.mimeType,
        ]
        metadata["filehash"] = job.fileHash
        do {
            let created = try await guardedByStall(limit: stallLimit) { [metadata] in
                try await transfer.create(endpoint: endpoint, headers: headers, size: size, metadata: metadata)
            }
            files.keep(job.uploadedFile, of: created.lastPathComponent, account: job.accountID)
            update(id) {
                $0.uploadURL = created
                $0.startsOver = nil
            }
            return (created, 0)
        } catch CoreError.http(status: 409) {
            // The video has its file already. Asked for a session, the server says so.
            update(id) { $0.asksSession = true }
            throw CoreError.http(status: 409)
        } catch CoreError.notFound {
            // A session made a moment ago may not be known everywhere yet: later, not never.
            guard canRefresh else { throw CoreError.http(status: 503) }
            try checkHeld(id)
            _ = try await reopen(id, videoID: ticket.videoID, endpoint: endpoint)
            return try await locate(id, endpoint: endpoint, headers: headers, canRefresh: false)
        }
    }

    /// The upload endpoint and a token of the job's own account that is still good, under the stall guard.
    private func endpoint(for id: UUID) async throws -> (url: URL, headers: [String: String]) {
        guard let job = job(id), signedInAccounts.contains(job.accountID) else { throw CancellationError() }
        let studio = self.studio
        return try await guardedByStall(limit: stallLimit) { try await studio.tusEndpoint() }
    }

    /// Sends the bytes the server does not have yet, one piece at a time. Any trouble is thrown: `run` waits and calls this
    /// again, which asks the server where it is.
    func sendBytes(_ id: UUID, file: URL) async throws {
        try await takeOverEarlierPiece(id)
        guard let size = job(id)?.fileSize else { return }
        var (endpoint, headers) = try await self.endpoint(for: id)
        line.goes(to: endpoint.host())
        var (location, offset) = try await place(id, endpoint: endpoint, headers: headers)
        has(id, offset)
        while offset < size {
            try checkHeld(id)
            try checkTurn(id)
            guard let job = job(id), let ticket = job.ticket else { throw CancellationError() }
            try UploadFileProblem.check(file, for: job)
            let most = line.pace.piece(
                recommended: ticket.chunkSize, least: ticket.minChunkSize, away: line.isAway, serverKeeps: serverKeepsPieces)
            let count = min(most, size - offset)
            let piece = try await pieces.write(id, from: file, offset: offset, count: count)
            defer { pieces.remove(piece) }
            line.backgroundTime.renew()
            let away = line.isAway
            do {
                let end = try await send(id, piece, to: location, bytes: offset..<offset + count, headers: headers)
                // While the app sleeps, iOS lets a piece wait: that time is not the line's either.
                has(id, end, isAnswer: end > offset && !away && !line.isAway)
                // The server has less than before: it lost something. It is right, and the upload stays the same one; the
                // short pause keeps the two from going round in circles.
                guard end > offset else { throw CoreError.http(status: 409) }
                offset = end
            } catch  where line.swapping.remove(id) != nil && !Task.isCancelled {
                (location, offset) = try await locate(id, endpoint: endpoint, headers: headers)
                has(id, offset)
            } catch CoreError.notFound {
                // Gone, or closed before it was complete (410): the next try opens it again.
                update(id) { $0.asksSession = true }
                throw CoreError.http(status: 503)
            } catch CoreError.http(status: 409) {
                // Mostly the place was wrong, and the next try asks for the right one. Refused twice at the same place, it is
                // about the upload: the video was finished by another one, which the server says when asked for a session.
                if line.refusedAt.updateValue(offset, forKey: id) == offset { update(id) { $0.asksSession = true } }
                throw CoreError.http(status: 409)
            }
            // The token of a long upload ends on the way: every piece has one that is still good.
            if offset < size { (endpoint, headers) = try await self.endpoint(for: id) }
        }
    }

    /// iOS goes on sending a piece while the app is closed. After a new start it is waited for, not sent again beside it.
    private func takeOverEarlierPiece(_ id: UUID) async throws {
        guard let job = job(id), let url = job.uploadURL else { return }
        let transfer = self.transfer
        let activity = UploadActivity()
        do {
            // It may be the last one, whose answer takes long (`lastAnswerLimit`).
            try await guardedByStall(limit: lastAnswerLimit, activity: activity) { [weak self] in
                try await transfer.takeOver(url) { sent in
                    activity.touch()
                    Task { @MainActor in self?.isSending(id, sent) }
                }
            }
        } catch is UploadStalled {}
        try checkHeld(id)
        pieces.removeAll(of: id)
    }

    /// How long the server may be quiet once it has the last byte of a file: it answers when the whole file is put together.
    private var lastAnswerLimit: Duration { stallLimit * 3 }

    /// How long a piece may be quiet. What has left this device can still be in its own buffers, half a megabyte at most, so
    /// a slow line may take longer to answer, and a line that is not known yet longest.
    private var quietLimit: Duration {
        guard let speed = line.pace.bytesPerSecond, speed > 0 else { return stallLimit * 2 }
        return min(stallLimit * 2, max(stallLimit * 3 / 4, stallLimit / 3 + .seconds(524_288 / speed)))
    }

    private func send(
        _ id: UUID, _ piece: URL, to location: URL, bytes: Range<Int64>, headers: [String: String]
    ) async throws -> Int64 {
        let (offset, size) = (bytes.lowerBound, bytes.upperBound - bytes.lowerBound)
        let transfer = self.transfer
        let activity = UploadActivity()
        let sent = SentBytes()
        let away = line.isAway
        let began = ContinuousClock.now
        let limit = quietLimit
        let waitsForTheFile = bytes.upperBound >= job(id)?.fileSize ?? .max && !line.pace.isKnownSlow
        let lastAnswerLimit = self.lastAnswerLimit
        let task = Task { [weak self] in
            try await guardedByStall(limit: limit, activity: activity) {
                let onSent: @Sendable (Int64) -> Void = { count in
                    activity.touch()
                    sent.value = count
                    if waitsForTheFile, count >= size { activity.allowSilence(of: lastAnswerLimit) }
                    Task { @MainActor in self?.isSending(id, count) }
                }
                // With the app open all pieces share one open connection, the one that also asks for the offset.
                guard away else {
                    return try await transfer.sendInFront(
                        chunk: piece, to: location, offset: offset, headers: headers, progress: onSent)
                }
                return waitsForTheFile
                    ? try await transfer.sendLast(
                        chunk: piece, to: location, offset: offset, headers: headers, progress: onSent)
                    : try await transfer.send(chunk: piece, to: location, offset: offset, headers: headers, progress: onSent)
            }
        }
        line.sending[id] = UploadPiece(offset: offset, size: size, task: task)
        defer { line.sending[id] = nil }
        do {
            let end = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            // While the app sleeps, the time also counts how long iOS let the piece wait; and the last piece's is mostly the
            // server putting the file together.
            if !away, !line.isAway, !waitsForTheFile {
                let couldShare = line.pace.isSlow == false
                line.arrived(end - offset, in: (ContinuousClock.now - began) / .seconds(1), sharing: line.sending.count)
                if !couldShare, line.pace.isSlow == false { kick() }
            }
            return end
        } catch {
            let swapped = line.swapping.contains(id)
            line.cuts[id] = UploadCut(offset: offset, size: size, sent: sent.value, away: away, swapped: swapped)
            if !swapped, !Task.isCancelled { lineBroke(error) }
            throw error
        }
    }

    /// The connection broke or fell silent. The next request gets a new one: on a dead one it would wait in vain.
    private func lineBroke(_ error: any Error) {
        guard error is UploadStalled || error is URLError else { return }
        line.broke(quiet: error is UploadStalled)
        transfer.leaveConnections()
    }

    /// What the server has now. `isAnswer`: it said so when a piece arrived with the app open.
    private func has(_ id: UUID, _ offset: Int64, isAnswer: Bool = false) {
        guard let job = job(id) else { return }
        line.answered()
        if let cut = line.cuts.removeValue(forKey: id) { learn(from: cut, offset) }
        let hasMore = offset > job.offset
        // The server got something: pauses begin small again.
        if hasMore {
            line.tries[id] = nil
            line.pace.gotThroughAway()
        }
        line.setWait(id, nil)
        line.saved(id, offset, of: job.fileSize, isAnswer: isAnswer)
        let before = job.savedFraction
        update(id) {
            $0.offset = offset
            $0.inFlight = 0
            $0.reached = max(offset, $0.reached ?? 0)
        }
        guard let now = self.job(id) else { return }
        if now.savedFraction > before { line.goingOn.remove(id) }
        if hasMore, offset < now.fileSize { askFinishByIfOld(id) }
    }

    private func learn(from cut: UploadCut, _ offset: Int64) {
        if offset > cut.offset {
            if offset < cut.offset + cut.size { defaults.set(true, forKey: Self.keepsKey) }
            return
        }
        // Little may still have been in this device's own buffers, so that proves nothing.
        if cut.sent > 1 << 20 || (cut.away && !cut.swapped) { defaults.set(false, forKey: Self.keepsKey) }
        if !cut.swapped { line.pace.lost(away: cut.away) }
    }

    private func isSending(_ id: UUID, _ bytes: Int64) {
        guard let job = job(id), job.state == .uploading, tasks[id] != nil else { return }
        update(id, save: false) { $0.inFlight = bytes }
        if !line.isOffline { line.setWait(id, nil) }
        line.moved(id, job.offset + bytes, of: job.fileSize)
    }
}

private final class SentBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Int64 = 0
    var value: Int64 {
        get { lock.withLock { bytes } }
        set { lock.withLock { bytes = newValue } }
    }
}
