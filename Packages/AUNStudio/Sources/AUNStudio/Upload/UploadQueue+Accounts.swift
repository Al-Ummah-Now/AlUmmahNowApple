import AUNCoreBridge
import Foundation

extension UploadQueue {
    // MARK: Holding and purging an account's uploads

    /// Thrown when an account's uploads did not stand still in time.
    struct NotHeld: Error {}

    /// Holds the uploads of an account, in every window, and returns once nothing of them is under way. Bytes on the wire
    /// are cut (they resume); a step the server may already be acting on (initiate, complete, schedule) gets its answer.
    func hold(_ accountID: String, within limit: Duration = .seconds(90)) async throws {
        stop(accountID)
        let deadline = ContinuousClock.now + limit
        while isUnderWay(accountID) {
            guard ContinuousClock.now < deadline else {
                release(accountID)
                throw NotHeld()
            }
            try? await Task.sleep(for: .milliseconds(25))
            // A pre-encode or a chunk that started while a step was waited for.
            stop(accountID)
        }
    }

    /// Lets the account's uploads go on, in every window.
    func release(_ accountID: String) {
        if heldAccounts.remove(accountID) != nil { kick() }
    }

    func completedReuploads(accountID: String?, channelID: String) -> [UUID] {
        jobs.filter { $0.accountID == accountID && $0.channelID == channelID && $0.reuploadVideoID != nil && $0.state == .done }
            .map(\.id)
    }

    func reportFailure(_ job: UploadJob, videoID: String, reason: String) {
        guard self.job(job.id)?.state == .failed, signedInAccounts.contains(job.accountID), !heldAccounts.contains(job.accountID),
            !purgedAccounts.contains(job.accountID)
        else {
            return
        }
        failureReports[job.id] = Task { [weak self, studio] in
            guard self?.job(job.id)?.state == .failed, !Task.isCancelled else { return }
            let success: Bool
            do {
                try Task.checkCancellation()
                try await studio.reportUploadFailure(
                    videoID: videoID, reason: reason, channelID: job.channelID, accountID: job.accountID)
                success = true
            } catch { success = false }
            guard !Task.isCancelled, let self else { return }
            if success { reportedFailures[job.accountID, default: [:]][job.channelID, default: 0] += 1 }
            finishedFailureReports[job.accountID, default: [:]][job.channelID, default: 0] += 1
            failureReports[job.id] = nil
        }
    }

    private func stop(_ accountID: String) {
        heldAccounts.insert(accountID)
        for job in jobs where job.accountID == accountID {
            failureReports.removeValue(forKey: job.id)?.cancel()
            preEncodeTasks[job.id]?.cancel()
            line.naps[job.id]?.cancel()
            if job.state == .uploading { tasks[job.id]?.cancel() }
        }
    }

    private func isUnderWay(_ accountID: String) -> Bool {
        taskAccounts.values.contains(accountID)
            || jobs.contains { $0.accountID == accountID && preEncodeTasks[$0.id] != nil }
    }

    /// Drops the uploads of an account that signed out on this device. A file that can't be removed is tried again at the
    /// next start.
    @discardableResult
    public func discardJobs(of accountID: String) -> Bool {
        setSignedInAccounts(signedInAccounts.subtracting([accountID]))
        mark(accountID)
        guard removeJobs(of: accountID) else { return false }
        unmark(accountID)
        return true
    }

    /// Keeps a deletion mark so an upload still unwinding cannot restore the deleted account’s jobs.
    func purgeJobs(of accountID: String) throws {
        setSignedInAccounts(signedInAccounts.subtracting([accountID]))
        mark(accountID)
        let clean = removeJobs(of: accountID)
        removeForgottenCopies()
        guard clean else { throw CoreError.upload("staged files left") }
    }

    /// The account signed in again: its uploads are taken again.
    public func clearPendingPurge(for accountID: String) {
        unmark(accountID)
    }

    private func mark(_ accountID: String) {
        purgedAccounts.insert(accountID)
        savePurged()
    }

    private func unmark(_ accountID: String) {
        guard purgedAccounts.remove(accountID) != nil else { return }
        savePurged()
    }

    private func savePurged() { defaults.set(purgedAccounts.sorted(), forKey: Self.pendingPurgesKey) }

    /// Keep failed deletions in the queue so a later launch can retry them.
    @discardableResult
    func removeJobs(of accountID: String) -> Bool {
        guard (try? store.read()) != nil else { return false }
        files.forget(account: accountID)
        let protected = Set((jobs.filter { $0.accountID != accountID } + removingJobs.values).map { $0.file.standardizedFileURL })
        let readers = Set(jobs.filter { tasks[$0.id] != nil || preEncodeTasks[$0.id] != nil }.map { $0.file.standardizedFileURL })
        var clean = true
        for job in jobs where job.accountID == accountID {
            failureReports.removeValue(forKey: job.id)?.cancel()
            if tasks[job.id] != nil || preEncodeTasks[job.id] != nil { remove(job.id); continue }
            let path = job.file.standardizedFileURL
            if protected.contains(path) || readers.contains(path) || Self.removeCopy(of: job) {
                jobs.removeAll { $0.id == job.id }
                termsResumes[job.id] = nil
                line.forget(job.id)
                notices?.forget(job.id)
            } else {
                clean = false
            }
        }
        return store.save(jobs) && clean
    }

    private static func removeCopy(of job: UploadJob) -> Bool {
        guard job.ownsFile, FileManager.default.fileExists(atPath: job.file.path) else { return true }
        do {
            try FileManager.default.removeItem(at: job.file)
            return true
        } catch {
            AUNLog.studio.error(
                "Failed removing staged upload file \(job.file.lastPathComponent, privacy: .public): \(error)")
            return false
        }
    }

    /// Copies from before this start that no queued upload and no form has: picked, and never sent. Whose they were is not
    /// known any more, and nobody can send them.
    private func removeForgottenCopies() {
        guard let saved = try? store.read() else { return }
        let wanted = (saved + jobs + removingJobs.values).map(\.file) + UploadComposer.pickedFiles
        let folders =
            (try? FileManager.default.contentsOfDirectory(at: store.copies, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders {
            let made = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let path = folder.standardizedFileURL.path
            guard made < Self.started, !wanted.contains(where: { $0.standardizedFileURL.path.hasPrefix(path) }) else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
