import AUNCoreBridge
import Foundation

extension UploadView {
    /// A picked file kept, nothing kept (unreadable or cancelled), or no room for its copy.
    enum ImportOutcome: Sendable {
        case file(PickedVideo?)
        case noRoom(NotEnoughSpace)

        init(_ body: () throws -> PickedVideo?) {
            do {
                self = .file(try body())
            } catch let error as NotEnoughSpace {
                self = .noRoom(error)
            } catch {
                self = .file(nil)
            }
        }
    }

    /// Keeps a picked file: a copy in the app's container on iOS, a security-scoped bookmark on the Mac. Throws
    /// [NotEnoughSpace] when the copy does not fit on the device.
    nonisolated static func importFile(_ url: URL) throws -> PickedVideo? {
        guard !Task.isCancelled else { return nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
            let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil)
            return PickedVideo.make(file: url, ownsFile: false, bookmark: bookmark)
        #else
            let copy: URL
            do {
                copy = try copyIntoContainer(url)
            } catch let error as NotEnoughSpace {
                throw error
            } catch {
                return nil
            }
            return PickedVideo.make(file: copy, ownsFile: true)
        #endif
    }

    /// Copies [url] into the app's container. Checks first that the copy fits with [StagingSpace.margin] to spare, and
    /// when the disk fills up during the copy anyway, removes the part copied: both throw [NotEnoughSpace].
    nonisolated static func copyIntoContainer(
        _ url: URL,
        freeBytes: (URL) -> Int64? = StagingSpace.freeBytes,
        write: (FileHandle, Data) throws -> Void = { try $0.write(contentsOf: $1) }
    ) throws -> URL {
        let directory = UploadStore.filesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeName = SafeInput.sanitizeFileName(url.lastPathComponent, fallback: "upload.mp4")
        let destination = directory.appending(path: safeName)
        let size = StagingSpace.fileSize(at: url)
        do {
            if let size, let free = freeBytes(directory),
                let shortfall = StagingSpace.shortfall(fileName: url.lastPathComponent, size: size, free: free)
            {
                throw shortfall
            }
            let source = try FileHandle(forReadingFrom: url)
            defer { try? source.close() }
            try Data().write(to: destination)
            let copy = try FileHandle(forWritingTo: destination)
            defer { try? copy.close() }
            while true {
                try Task.checkCancellation()
                let copied = try autoreleasepool {
                    guard let chunk = try source.read(upToCount: 1024 * 1024), !chunk.isEmpty else { return false }
                    try write(copy, chunk)
                    return true
                }
                if !copied { break }
            }
            return destination
        } catch {
            try? FileManager.default.removeItem(at: directory)
            if !(error is NotEnoughSpace), StagingSpace.isOutOfSpace(error) {
                // Free space as it is now that the part copied is gone.
                let free = freeBytes(UploadStore.filesDirectory) ?? 0
                throw NotEnoughSpace(
                    fileName: url.lastPathComponent, needed: (size ?? 0) + StagingSpace.margin, free: free)
            }
            throw error
        }
    }

    /// [moveIntoContainer] for a Photos copy: the file kept, no room for it, or nil when it could not be kept.
    nonisolated static func stage(_ url: URL) -> Result<URL, NotEnoughSpace>? {
        do {
            return .success(try moveIntoContainer(url))
        } catch let error as NotEnoughSpace {
            return .failure(error)
        } catch {
            return nil
        }
    }

    /// Moves a file the app already owns (a Photos copy in the temporary folder) into the container: on the same
    /// volume that takes no more space. Copies, with the free-space check, when it can't be moved.
    nonisolated static func moveIntoContainer(_ url: URL) throws -> URL {
        let directory = UploadStore.filesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeName = SafeInput.sanitizeFileName(url.lastPathComponent, fallback: "upload.mp4")
        let destination = directory.appending(path: safeName)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: directory)
            return try copyIntoContainer(url)
        }
    }
}
