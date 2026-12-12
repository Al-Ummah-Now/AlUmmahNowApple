import AUNCoreBridge
import Foundation
import Observation

@MainActor @Observable
public final class DuplicatesModel {
    let service: any DuplicateServicing
    var channelID: String?
    let collection: DuplicateCollection?
    var confidence: DuplicateConfidence?
    var errorCode: String?
    var preview: DuplicatePreview?
    private(set) var groups: [DuplicateGroup] = []
    private(set) var trash: [DuplicateTrashItem] = []
    private(set) var entries: [DuplicateEntries] = []
    private(set) var lastScannedAt: Date?
    private(set) var canBulkRemove = false
    private(set) var comparison: DuplicateGroup?
    private(set) var selected: Set<String> = []
    private(set) var entryKeepers: [String: String] = [:]
    private(set) var job: DuplicateJob?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var showTrash = false
    private var revision: String?
    private var generation = 0
    private var ownAction: ((UUID) async throws -> DuplicateJob)?
    private let onFeatureOff: () async -> Void

    public init(
        service: any DuplicateServicing, channelID: String? = nil, collection: DuplicateCollection? = nil,
        onFeatureOff: @escaping () async -> Void = {}
    ) {
        self.service = service
        self.channelID = channelID
        self.collection = collection
        self.onFeatureOff = onFeatureOff
    }

    var canRetryJob: Bool { job?.status == .failed && ownAction != nil }

    var playlistSelection: [DuplicateEntryRemoval] {
        var remaining = 100
        var selection: [DuplicateEntryRemoval] = []
        for group in entries {
            let keeper = entryKeepers[group.id] ?? group.suggestedKeeperEntryID
            let removals = Array(group.entries.lazy.map(\.id).filter { $0 != keeper }.prefix(remaining))
            guard !removals.isEmpty else { continue }
            selection.append(DuplicateEntryRemoval(videoID: group.id, keeperEntryID: keeper, removeEntryIDs: removals))
            remaining -= removals.count
            if remaining == 0 { break }
        }
        return selection
    }

    func load(trash: Bool? = nil) async {
        if let trash { showTrash = trash }
        generation += 1
        let current = generation
        isLoading = true
        errorCode = nil
        defer { if generation == current { isLoading = false } }
        do {
            if let collection {
                try await loadEntries(collection, generation: current)
            } else if showTrash {
                try await loadTrash(generation: current)
            } else {
                try await loadGroups(generation: current)
            }
        } catch {
            if generation == current { await handle(error, refreshStaleRevision: false) }
        }
    }

    private func loadGroups(generation current: Int) async throws {
        var cursor: String?
        var items: [DuplicateGroup] = []
        let filter = confidence
        repeat {
            let page = try await service.groups(channelID: channelID, confidence: filter, cursor: cursor)
            guard generation == current else { return }
            if cursor == nil {
                canBulkRemove = page.canBulkRemove
                lastScannedAt = page.lastScannedAt
                discover(page.activeJobs)
            }
            items += page.items
            cursor = page.nextCursor
        } while cursor != nil
        groups = items
    }

    private func loadTrash(generation current: Int) async throws {
        var cursor: String?
        var items: [DuplicateTrashItem] = []
        repeat {
            let page = try await service.trash(channelID: channelID, cursor: cursor)
            guard generation == current else { return }
            if cursor == nil { discover(page.activeJobs) }
            items += page.items
            cursor = page.nextCursor
        } while cursor != nil
        trash = items
    }

    private func loadEntries(_ collection: DuplicateCollection, generation current: Int) async throws {
        var cursor: String?
        var items: [DuplicateEntries] = []
        var snapshotRevision: String?
        repeat {
            let page = try await service.entries(collection: collection, cursor: cursor)
            guard generation == current else { return }
            if cursor == nil {
                snapshotRevision = page.revision
                discover(page.activeJobs)
            }
            guard snapshotRevision == page.revision else { throw DuplicateError("stale_revision") }
            items += page.items
            cursor = page.nextCursor
        } while cursor != nil
        revision = snapshotRevision
        entries = items
        entryKeepers = [:]
    }

    func compare(_ id: String) async {
        await perform {
            comparison = try await service.group(id: id)
            selected = []
        }
    }

    func closeComparison() {
        comparison = nil
        selected = []
    }

    func toggle(_ video: DuplicateVideo) {
        guard let comparison, comparison.canRemove, comparison.keeperID != video.id, video.canRemove else { return }
        if selected.remove(video.id) == nil, selected.count < 100 { selected.insert(video.id) }
    }

    func pin(_ keeperID: String) async {
        guard let group = comparison, !group.crossChannel else { return }
        await perform {
            comparison = try await service.keep(
                id: group.id, revision: group.revision, keeperID: keeperID, key: UUID())
            selected.remove(keeperID)
            if let comparison, let index = groups.firstIndex(where: { $0.id == group.id }) {
                groups[index] = comparison
            }
        }
    }

    func dismiss() async {
        guard let group = comparison else { return }
        await perform {
            try await service.dismiss(id: group.id, revision: group.revision, key: UUID())
            closeComparison()
            await load()
        }
    }

    func remove() async {
        guard let group = comparison, !selected.isEmpty else { return }
        let ids = selected.sorted()
        await enqueue { [service] key in
            try await service.remove(
                id: group.id, revision: group.revision, keeperID: group.keeperID, removeIDs: ids, key: key)
        }
        if job?.kind == .remove, job?.status.isActive == true { closeComparison() }
    }

    func previewBulk() async {
        guard canBulkRemove else { return }
        await perform { preview = try await service.preview(channelID: channelID, key: UUID()) }
    }

    func removeBulk(_ confirmed: DuplicatePreview) async {
        guard canBulkRemove, let id = confirmed.id, confirmed.videoCount > 0 else { return }
        preview = nil
        await enqueue { [service] key in try await service.bulkRemove(previewID: id, key: key) }
    }

    func scan() async {
        await enqueue { [service, channelID] key in try await service.scan(channelID: channelID, key: key) }
    }

    func restore(_ item: DuplicateTrashItem) async {
        guard item.canRestore else { return }
        await enqueue { [service] key in try await service.restore(videoID: item.id, key: key) }
    }

    func keepEntry(_ entry: DuplicateEntry, in group: DuplicateEntries) {
        entryKeepers[group.id] = entry.id
    }

    func removeEntries() async {
        guard let collection, let revision else { return }
        let selection = playlistSelection
        guard !selection.isEmpty else { return }
        await enqueue { [service] key in
            try await service.removeEntries(collection: collection, revision: revision, groups: selection, key: key)
        }
    }

    func retryJob() async {
        if canRetryJob, let ownAction { await enqueue(ownAction) }
    }

    func observeJob() async {
        guard let job, job.status.isActive else { return }
        do {
            for try await update in service.updates(for: job) {
                guard self.job?.id == update.id else { return }
                self.job = update
                if !update.status.isActive {
                    await load()
                    return
                }
            }
        } catch {
            await handle(error)
        }
    }

    private func discover(_ jobs: [DuplicateJob]) {
        if job == nil { job = jobs.first }
    }

    private func enqueue(_ action: @escaping (UUID) async throws -> DuplicateJob) async {
        guard job?.status.isActive != true else { return }
        await perform {
            job = try await action(UUID())
            ownAction = action
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        errorCode = nil
        defer { isWorking = false }
        do {
            try await action()
        } catch {
            await handle(error)
        }
    }

    private func handle(_ error: Error, refreshStaleRevision: Bool = true) async {
        guard !(error is CancellationError) else { return }
        let issue = error as? DuplicateError
        if issue?.code == "stale_revision", refreshStaleRevision {
            let prior = comparison?.id
            closeComparison()
            await load()
            if let prior { comparison = try? await service.group(id: prior) }
        }
        errorCode = issue?.code ?? "service_unavailable"
        if issue?.code == "feature_off" { await onFeatureOff() }
        if let jobID = issue?.jobID, let existing = try? await service.job(id: jobID) {
            job = existing
            ownAction = nil
            if existing.status.isActive { errorCode = nil }
        }
    }
}
