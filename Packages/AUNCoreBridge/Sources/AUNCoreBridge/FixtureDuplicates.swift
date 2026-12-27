import Foundation

public actor FixtureDuplicates: DuplicateServicing {
    private var groupsByID: [String: DuplicateGroup] = [:]
    private var discarded: [DuplicateTrashItem] = []
    private var jobs: [String: DuplicateJob] = [:]
    private var previews: [String: [DuplicateGroup]] = [:]
    private var cleaned: Set<DuplicateCollection> = []
    private var scannedAt: Date?
    private var failScan: Bool

    public init(failScan: Bool = false) {
        self.failScan = failScan
        for (confidence, item) in zip(DuplicateConfidence.allCases, FixtureLibrary.items) {
            let id = confidence.rawValue
            let videos = (1...2).map { index in
                Self.video(id: "\(id)-\(index)", item: item, index: index, confidence: confidence)
            }
            groupsByID[id] = DuplicateGroup(
                id: id, revision: UUID().uuidString, confidence: confidence, suggestedKeeperID: videos[0].id,
                pinnedKeeperID: nil, members: videos, canRemove: true)
        }
    }

    private static func video(
        id: String, item: FixtureLibrary.Item, index: Int, confidence: DuplicateConfidence
    ) -> DuplicateVideo {
        DuplicateVideo(
            id: id, title: item.title, thumbnailURL: FixtureLibrary.thumbnail(item.thumb, arabic: false),
            arabicThumbnailURL: FixtureLibrary.thumbnail(item.thumb, arabic: true), channel: FixtureLibrary.channelName,
            durationSeconds: Int(item.seconds) + (confidence == .exact ? 0 : index), views: item.views / index,
            canRemove: true, sizeBytes: confidence == .exact ? 265_000_000 : nil,
            uploadedAt: Calendar.current.date(byAdding: .day, value: -item.age - index + 1, to: .now),
            captionLanguages: index == 1 ? ["ar", "en"] : [],
            playlists: index == 1 ? [LocalizedText(en: "Friday khutbahs", ar: "خطب الجمعة")] : [])
    }

    public func groups(channelID: String?, confidence: DuplicateConfidence?, cursor: String?) -> DuplicateGroups {
        let items = DuplicateConfidence.allCases.compactMap { groupsByID[$0.rawValue] }
            .filter { confidence == nil || $0.confidence == confidence }
        return DuplicateGroups(
            items: items, nextCursor: nil, lastScannedAt: scannedAt, activeJobs: [], canBulkRemove: true)
    }

    public func group(id: String) throws -> DuplicateGroup {
        guard let group = groupsByID[id] else { throw DuplicateError("not_found") }
        return group
    }

    public func keep(id: String, revision: String, keeperID: String?, key: UUID) throws -> DuplicateGroup {
        var group = try checkedGroup(id, revision: revision)
        guard keeperID == nil || group.members.contains(where: { $0.id == keeperID }) else {
            throw DuplicateError("ineligible_selection")
        }
        if group.pinnedKeeperID != keeperID {
            group.pinnedKeeperID = keeperID
            group.revision = UUID().uuidString
            groupsByID[id] = group
        }
        return group
    }

    public func dismiss(id: String, revision: String, key: UUID) throws {
        _ = try checkedGroup(id, revision: revision)
        groupsByID[id] = nil
    }

    public func remove(
        id: String, revision: String, keeperID: String, removeIDs: [String], key: UUID
    ) throws -> DuplicateJob {
        if let job = jobs[key.uuidString] { return job }
        let group = try checkedGroup(id, revision: revision)
        let selected = group.members.filter { removeIDs.contains($0.id) && $0.canRemove }
        guard group.keeperID == keeperID, !removeIDs.contains(keeperID), !selected.isEmpty,
            selected.count == removeIDs.count
        else { throw DuplicateError("ineligible_selection") }
        moveToTrash(group, selected: selected)
        return enqueue(.remove, key: key, total: selected.count)
    }

    public func preview(channelID: String?, key: UUID) -> DuplicatePreview {
        let exact = previews[key.uuidString] ?? groupsByID.values.filter { $0.confidence == .exact && $0.canRemove }
        guard !exact.isEmpty else {
            return DuplicatePreview(id: nil, groupCount: 0, videoCount: 0, expiresAt: nil)
        }
        previews[key.uuidString] = exact
        return DuplicatePreview(
            id: key.uuidString, groupCount: exact.count,
            videoCount: exact.reduce(0) { $0 + $1.members.count - 1 }, expiresAt: .now.addingTimeInterval(300))
    }

    public func bulkRemove(previewID: String, key: UUID) throws -> DuplicateJob {
        if let job = jobs[key.uuidString] { return job }
        guard let exact = previews[previewID] else { throw DuplicateError("preview_expired") }
        for group in exact { _ = try checkedGroup(group.id, revision: group.revision) }
        for group in exact { moveToTrash(group, selected: group.members.filter { $0.id != group.keeperID }) }
        return enqueue(.bulkRemove, key: key, total: exact.reduce(0) { $0 + $1.members.count - 1 })
    }

    public func scan(channelID: String?, key: UUID) -> DuplicateJob {
        if let job = jobs[key.uuidString] { return job }
        return enqueue(.scan, key: key, total: groupsByID.count)
    }

    public func trash(channelID: String?, cursor: String?) -> DuplicateTrash {
        DuplicateTrash(items: discarded, nextCursor: nil, activeJobs: [])
    }

    public func restore(videoID: String, key: UUID) throws -> DuplicateJob {
        if let job = jobs[key.uuidString] { return job }
        guard let index = discarded.firstIndex(where: { $0.id == videoID }) else { throw DuplicateError("not_deleted") }
        discarded.remove(at: index)
        return enqueue(.restore, key: key, total: 1)
    }

    public func entries(collection: DuplicateCollection, cursor: String?) -> DuplicatePlaylist {
        let items =
            cleaned.contains(collection)
            ? []
            : [
                DuplicateEntries(
                    videoID: "garden",
                    video: Self.video(
                        id: "garden", item: FixtureLibrary.items[3], index: 1, confidence: .exact),
                    suggestedKeeperEntryID: "first",
                    entries: [
                        DuplicateEntry(id: "first", position: 1, addedAt: try? Date("2026-12-04T12:00:00Z", strategy: .iso8601)),
                        DuplicateEntry(id: "second", position: 4, addedAt: try? Date("2026-12-07T12:00:00Z", strategy: .iso8601)),
                    ])
            ]
        let shown = FixtureLongPages.repeated(items) { group, round in
            DuplicateEntries(
                videoID: "\(group.videoID)-\(round)", video: group.video,
                suggestedKeeperEntryID: "\(group.suggestedKeeperEntryID)-\(round)",
                entries: group.entries.map {
                    DuplicateEntry(id: "\($0.id)-\(round)", position: $0.position, addedAt: $0.addedAt)
                })
        }
        return DuplicatePlaylist(
            items: shown, revision: items.isEmpty ? "clean" : "repeated", nextCursor: nil, activeJobs: [])
    }

    public func removeEntries(
        collection: DuplicateCollection, revision: String, groups: [DuplicateEntryRemoval], key: UUID
    ) throws -> DuplicateJob {
        if let job = jobs[key.uuidString] { return job }
        let playlist = entries(collection: collection, cursor: nil)
        guard playlist.revision == revision else { throw DuplicateError("stale_revision") }
        guard let group = groups.first, groups.count == 1, group.videoID == "garden",
            Set([group.keeperEntryID] + group.removeEntryIDs) == Set(["first", "second"]),
            group.removeEntryIDs.count == 1
        else { throw DuplicateError("ineligible_selection") }
        cleaned.insert(collection)
        return enqueue(.playlistRemove, key: key, total: 1)
    }

    public func job(id: String) throws -> DuplicateJob {
        guard let job = jobs[id] else { throw DuplicateError("not_found") }
        return job
    }

    public nonisolated func updates(for job: DuplicateJob) -> AsyncThrowingStream<DuplicateJob, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .milliseconds(450))
                    continuation.yield(await self.start(job))
                    try await Task.sleep(for: .seconds(2))
                    let finished = await self.finish(job)
                    continuation.yield(finished)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func checkedGroup(_ id: String, revision: String) throws -> DuplicateGroup {
        let group = try group(id: id)
        guard group.revision == revision else { throw DuplicateError("stale_revision") }
        return group
    }

    private func moveToTrash(_ group: DuplicateGroup, selected: [DuplicateVideo]) {
        let now = Date.now
        discarded.insert(
            contentsOf: selected.map {
                DuplicateTrashItem(
                    video: $0, removedAt: now, restorableUntil: now.addingTimeInterval(30 * 86400), canRestore: true)
            }, at: 0)
        var updated = group
        let removed = Set(selected.map(\.id))
        updated.members.removeAll { removed.contains($0.id) }
        updated.revision = UUID().uuidString
        groupsByID[group.id] = updated.members.count > 1 ? updated : nil
    }

    private func enqueue(_ kind: DuplicateJob.Kind, key: UUID, total: Int) -> DuplicateJob {
        let job = DuplicateJob(id: key.uuidString, kind: kind, status: .queued, processed: 0, total: total, errorCode: nil)
        jobs[job.id] = job
        return job
    }

    private func start(_ job: DuplicateJob) -> DuplicateJob {
        let running = Self.update(job, status: .running)
        jobs[job.id] = running
        return running
    }

    private func finish(_ job: DuplicateJob) -> DuplicateJob {
        let status: DuplicateJob.Status
        if job.kind == .scan && failScan {
            failScan = false
            status = .failed
        } else {
            if job.kind == .scan { scannedAt = .now }
            status = .succeeded
        }
        let finished = Self.update(job, status: status)
        jobs[job.id] = finished
        return finished
    }

    private static func update(_ job: DuplicateJob, status: DuplicateJob.Status) -> DuplicateJob {
        DuplicateJob(
            id: job.id, kind: job.kind, status: status, processed: status == .succeeded ? job.total ?? 0 : 0,
            total: job.total, errorCode: status == .failed ? "service_unavailable" : nil)
    }
}
