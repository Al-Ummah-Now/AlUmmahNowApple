import AUNCoreBridge
import Foundation

extension UploadQueue {
    /// The TUS upload URL and how much the server has: the saved upload, the reused one, or a new one.
    private func locate(_ id: UUID, endpoint: URL, headers: [String: String], canRefresh: Bool = true) async throws -> (
        URL, Int64
    ) {
        guard let job = job(id), var ticket = job.ticket else { throw CancellationError() }
        let transfer = self.transfer
        var location = job.uploadURL
        if let reused = ticket.tusUploadID, !SafeInput.isSafePathSegment(reused) { throw CoreError.invalid("tusUploadId") }
        if location == nil, let reused = ticket.tusUploadID, ticket.tusUploadFileSize.map({ $0 == job.fileSize }) ?? true {
            location = endpoint.appending(path: reused)
        }
        if let known = location {
            do {
                return (
                    known, try await guardedByStall(limit: stallLimit) { try await transfer.offset(of: known, headers: headers) }
                )
            } catch CoreError.notFound {
                try checkHeld(id)
                // The proxy session expired: ask for a new one and start a new TUS upload.
                ticket = try await studio.resumeUpload(
                    videoID: ticket.videoID, channelID: job.channelID, accountID: job.accountID)
                let fresh = ticket
                update(id) {
                    $0.ticket = fresh
                    $0.uploadURL = nil
                }

            }
        }
        let size = job.fileSize
        let metadata = [
            "tusSessionId": ticket.tusSessionID, "videoId": ticket.videoID, "filename": job.fileName,
            "filetype": job.mimeType,
        ]
        let created: URL
        do {
            created = try await guardedByStall(limit: stallLimit) {
                try await transfer.create(endpoint: endpoint, headers: headers, size: size, metadata: metadata)
            }
        } catch CoreError.notFound {
            update(id) {
                if job.reuploadVideoID != nil { $0.ticket = nil }
                $0.uploadURL = nil
            }
            guard canRefresh else { throw CoreError.notFound }
            try checkHeld(id)
            let fresh = try await studio.resumeUpload(videoID: ticket.videoID, channelID: job.channelID, accountID: job.accountID)
            update(id) { $0.ticket = fresh }
            return try await locate(id, endpoint: endpoint, headers: headers, canRefresh: false)
        }
        update(id) { $0.uploadURL = created }
        return (created, 0)
    }

    /// The upload endpoint and the token of the job's own account, under the stall guard. It refuses (cancels) when
    /// another account has become the active one: that token is not this job's.
    private func endpoint(for id: UUID) async throws -> (url: URL, headers: [String: String]) {
        guard let job = job(id), job.accountID == accountID else { throw CancellationError() }
        let studio = self.studio
        return try await guardedByStall(limit: stallLimit) { try await studio.tusEndpoint() }
    }

    /// Sends the bytes the server does not have yet, one chunk file at a time.
    func sendBytes(_ id: UUID, file: URL) async throws {
        guard let job = job(id), let ticket = job.ticket else { return }
        let transfer = self.transfer
        var (endpoint, headers) = try await self.endpoint(for: id)
        let (location, start) = try await locate(id, endpoint: endpoint, headers: headers)
        var offset = start
        update(id) { $0.offset = offset }

        let chunkSize = Int64(max(1 << 20, min(self.job(id)?.ticket?.chunkSize ?? ticket.chunkSize, 90 << 20)))
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let chunkFile = FileManager.default.temporaryDirectory.appending(path: "studio-chunk-\(id.uuidString)")
        defer { try? FileManager.default.removeItem(at: chunkFile) }
        var attempts = 0
        var stalls = 0
        while offset < job.fileSize {
            try Task.checkCancellation()
            try handle.seek(toOffset: UInt64(offset))
            let data = try handle.read(upToCount: Int(min(chunkSize, job.fileSize - offset))) ?? Data()
            guard !data.isEmpty else { throw CoreError.upload("file ended early") }
            try data.write(to: chunkFile, options: .atomic)
            do {
                let start = offset
                let activity = UploadActivity()
                let sendHeaders = headers
                offset = try await guardedByStall(limit: stallLimit, activity: activity) { [weak self] in
                    try await transfer.send(chunk: chunkFile, to: location, offset: start, headers: sendHeaders) {
                        [weak self] sent in
                        activity.touch()
                        Task { @MainActor in self?.update(id, save: false) { $0.inFlight = sent } }
                    }
                }
                attempts = 0
                stalls = 0
                update(id) {
                    $0.offset = offset
                    $0.inFlight = 0
                }
            } catch let error as CoreError where error == .signInRequired && attempts == 0 {
                attempts += 1
                (endpoint, headers) = try await self.endpoint(for: id)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CoreError where error == .cancelled || error.refusal != nil {
                throw error
            } catch is UploadStalled {
                // Nothing moved for the whole limit: ask the server where it is and send the chunk again, once.
                stalls += 1
                guard stalls <= Self.stallRetries else { throw UploadStalled() }
                (endpoint, headers) = try await self.endpoint(for: id)
                let current = headers
                // The chunk may have landed before the silence: take the server's offset, and save it. An offset that
                // stalls too, or a session that is gone (404), ends the job here; Retry opens the upload again.
                offset = try await guardedByStall(limit: stallLimit) { try await transfer.offset(of: location, headers: current) }
                update(id) {
                    $0.offset = offset
                    $0.inFlight = 0
                }
            } catch {
                attempts += 1
                guard attempts <= 4 else { throw error }
                try await Task.sleep(for: .seconds(Double(attempts * attempts)))
                (endpoint, headers) = try await self.endpoint(for: id)
                let current = headers
                offset =
                    (try? await guardedByStall(limit: stallLimit) { try await transfer.offset(of: location, headers: current) })
                    ?? offset
                update(id) { $0.inFlight = 0 }
            }
        }
    }
}
