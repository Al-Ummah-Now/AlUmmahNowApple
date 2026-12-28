import Foundation

/// The pieces of a video on their way. iOS sends them from a file, also when the app is closed, so they are beside the
/// queue and not in the temporary folder, which iOS may empty.
struct UploadPieces: Sendable {
    let folder: URL

    init(beside store: UploadStore) {
        folder = store.url.deletingLastPathComponent().appending(path: "Pieces", directoryHint: .isDirectory)
    }

    /// Every piece has its own name: a piece iOS may still be sending is never written over.
    func write(_ id: UUID, from source: URL, offset: Int64, count: Int64) async throws -> URL {
        let piece = folder.appending(path: "\(id.uuidString)-\(offset)-\(UUID().uuidString.prefix(8))")
        try await Task.detached { [folder] in
            var folder = folder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            try input.seek(toOffset: UInt64(offset))
            #if os(macOS)
                try Data().write(to: piece)
            #else
                // iOS reads it while the phone is locked.
                try Data().write(to: piece, options: .completeFileProtectionUntilFirstUserAuthentication)
            #endif
            let output = try FileHandle(forWritingTo: piece)
            defer { try? output.close() }
            var left = count
            do {
                while left > 0 {
                    try autoreleasepool {
                        guard let bytes = try input.read(upToCount: Int(min(left, 1 << 20))), !bytes.isEmpty else {
                            throw UploadFileProblem.changed
                        }
                        try output.write(contentsOf: bytes)
                        left -= Int64(bytes.count)
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: piece)
                throw error
            }
        }.value
        return piece
    }

    func remove(_ piece: URL) { try? FileManager.default.removeItem(at: piece) }

    /// Pieces of `id`, once nothing sends them any more.
    func removeAll(of id: UUID) { remove { $0.hasPrefix(id.uuidString) } }

    /// Pieces of uploads that are not in the queue.
    func removeAll(except ids: Set<UUID>) { remove { name in !ids.contains { name.hasPrefix($0.uuidString) } } }

    private func remove(where matches: (String) -> Bool) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where matches(name) {
            remove(folder.appending(path: name))
        }
    }
}

/// The video on this device is not there any more, or is another one than was picked.
enum UploadFileProblem: Error, Equatable {
    case gone, changed

    /// Throws when `file` is not what `job` began with.
    static func check(_ file: URL, for job: UploadJob) throws {
        guard let found = try? FileManager.default.attributesOfItem(atPath: file.path) else { throw UploadFileProblem.gone }
        guard (found[.size] as? NSNumber)?.int64Value == job.fileSize else { throw UploadFileProblem.changed }
        if let before = job.fileModified, let now = found[.modificationDate] as? Date, abs(now.timeIntervalSince(before)) > 1 {
            throw UploadFileProblem.changed
        }
    }

    static func modified(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }
}
