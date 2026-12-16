import AUNCoreBridge
import Foundation

extension UploadView {
    /// Keeps a picked file: a copy in the app's container on iOS, a security-scoped bookmark on the Mac.
    nonisolated static func importFile(_ url: URL) -> PickedVideo? {
        guard !Task.isCancelled else { return nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
            let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil)
            return PickedVideo.make(file: url, ownsFile: false, bookmark: bookmark)
        #else
            guard let copy = try? copyIntoContainer(url) else { return nil }
            return PickedVideo.make(file: copy, ownsFile: true)
        #endif
    }

    nonisolated static func copyIntoContainer(_ url: URL) throws -> URL {
        let directory = UploadStore.filesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeName = SafeInput.sanitizeFileName(url.lastPathComponent, fallback: "upload.mp4")
        let destination = directory.appending(path: safeName)
        do {
            let source = try FileHandle(forReadingFrom: url)
            defer { try? source.close() }
            try Data().write(to: destination)
            let copy = try FileHandle(forWritingTo: destination)
            defer { try? copy.close() }
            while true {
                try Task.checkCancellation()
                let copied = try autoreleasepool {
                    guard let chunk = try source.read(upToCount: 1024 * 1024), !chunk.isEmpty else { return false }
                    try copy.write(contentsOf: chunk)
                    return true
                }
                if !copied { break }
            }
            return destination
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
