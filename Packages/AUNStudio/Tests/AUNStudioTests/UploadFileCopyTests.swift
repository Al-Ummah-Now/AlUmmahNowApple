import Foundation
import Testing

@testable import AUNStudio

@Suite(.timeLimit(.minutes(2)))
struct UploadFileCopyTests {
    @Test func stagesALargeVideoThroughItsLastChunk() throws {
        let source = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: source) }
        try Data().write(to: source)
        let writer = try FileHandle(forWritingTo: source)
        let size: UInt64 = 256 * 1024 * 1024
        try writer.seek(toOffset: size)
        let marker = Data([1, 2, 3, 4])
        try writer.write(contentsOf: marker)
        try writer.close()
        let result = try UploadView.copyIntoContainer(source)
        defer { try? FileManager.default.removeItem(at: result.deletingLastPathComponent()) }
        let reader = try FileHandle(forReadingFrom: result)
        defer { try? reader.close() }
        #expect(try reader.seekToEnd() == size + 4)
        try reader.seek(toOffset: size)
        #expect(try reader.readToEnd() == marker)
    }
}
