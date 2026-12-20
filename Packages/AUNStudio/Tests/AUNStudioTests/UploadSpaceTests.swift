import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// The free-space check before a picked video is copied into the app, and a disk that fills up during the copy.
@Suite(.timeLimit(.minutes(2)))
struct UploadSpaceTests {
    private static let gigabyte: Int64 = 1_000_000_000

    /// A file of [size] bytes (sparse), named uniquely so its copy can be looked for afterwards.
    private func source(size: UInt64 = 3 * 1024 * 1024) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        try Data().write(to: url)
        let writer = try FileHandle(forWritingTo: url)
        try writer.seek(toOffset: size - 1)
        try writer.write(contentsOf: Data([1]))
        try writer.close()
        return url
    }

    /// Copies of [name] left in Studio's upload folder.
    private func copies(named name: String) -> [URL] {
        let folders =
            (try? FileManager.default.contentsOfDirectory(
                at: UploadStore.filesDirectory, includingPropertiesForKeys: nil)) ?? []
        return folders.map { $0.appending(path: name) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    @Test func aVideoFitsOnlyWithTheMarginToSpare() {
        let size = 40 * Self.gigabyte
        #expect(StagingSpace.shortfall(fileName: "a.mp4", size: size, free: size + StagingSpace.margin) == nil)
        let short = StagingSpace.shortfall(fileName: "a.mp4", size: size, free: size)
        #expect(short == NotEnoughSpace(fileName: "a.mp4", needed: size + StagingSpace.margin, free: size))
        #expect(StagingSpace.shortfall(fileName: "a.mp4", size: 0, free: -1)?.free == 0)
    }

    @Test func refusesBeforeCopyingWhenTheVideoDoesNotFit() throws {
        let url = try source()
        defer { try? FileManager.default.removeItem(at: url) }
        var writes = 0
        #expect(
            throws: NotEnoughSpace(
                fileName: url.lastPathComponent, needed: 3 * 1024 * 1024 + StagingSpace.margin, free: Self.gigabyte / 10)
        ) {
            try UploadView.copyIntoContainer(
                url, freeBytes: { _ in Self.gigabyte / 10 },
                write: { _, _ in writes += 1 })
        }
        #expect(writes == 0)
        #expect(copies(named: url.lastPathComponent).isEmpty)
    }

    @Test func aDiskThatFillsDuringTheCopyLeavesNoPartialCopy() throws {
        let url = try source()
        defer { try? FileManager.default.removeItem(at: url) }
        var free: Int64 = 100 * Self.gigabyte
        var writes = 0
        let thrown = #expect(throws: NotEnoughSpace.self) {
            try UploadView.copyIntoContainer(
                url, freeBytes: { _ in free },
                write: { handle, chunk in
                    writes += 1
                    if writes == 2 {
                        free = 12_000_000
                        throw CocoaError(
                            .fileWriteOutOfSpace, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])
                    }
                    try handle.write(contentsOf: chunk)
                })
        }
        #expect(thrown?.needed == 3 * 1024 * 1024 + StagingSpace.margin)
        #expect(thrown?.free == 12_000_000)
        #expect(copies(named: url.lastPathComponent).isEmpty)
    }

    @Test func otherCopyErrorsAreNotTakenForAFullDisk() throws {
        let url = try source()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: CocoaError.self) {
            try UploadView.copyIntoContainer(
                url, freeBytes: { _ in 100 * Self.gigabyte },
                write: { _, _ in throw CocoaError(.fileWriteNoPermission) })
        }
        #expect(copies(named: url.lastPathComponent).isEmpty)
    }

    @Test func recognisesAFullDiskUnderOtherErrors() {
        #expect(StagingSpace.isOutOfSpace(POSIXError(.ENOSPC)))
        #expect(StagingSpace.isOutOfSpace(CocoaError(.fileWriteOutOfSpace)))
        let wrapped = NSError(
            domain: "PHPhotosErrorDomain", code: 3, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])
        #expect(StagingSpace.isOutOfSpace(wrapped))
        #expect(!StagingSpace.isOutOfSpace(POSIXError(.EACCES)))
    }

    @Test func aVideoThatFitsIsCopiedWhole() throws {
        let url = try source()
        defer { try? FileManager.default.removeItem(at: url) }
        let copy = try UploadView.copyIntoContainer(url, freeBytes: { _ in 100 * Self.gigabyte })
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        #expect(StagingSpace.fileSize(at: copy) == 3 * 1024 * 1024)
    }

    @Test func aPhotosCopyIsMovedNotCopiedAgain() throws {
        let url = try source()
        defer { try? FileManager.default.removeItem(at: url) }
        let moved = try UploadView.moveIntoContainer(url)
        defer { try? FileManager.default.removeItem(at: moved.deletingLastPathComponent()) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(StagingSpace.fileSize(at: moved) == 3 * 1024 * 1024)
    }

    @Test func theDeviceReportsItsFreeSpace() throws {
        let free = try #require(StagingSpace.freeBytes(at: FileManager.default.temporaryDirectory))
        #expect(free > 0)
    }

    @Test func saysHowMuchIsNeededAndHowMuchIsFree() {
        let shortfall = NotEnoughSpace(fileName: "talk.mp4", needed: 40_500_000_000, free: 3_100_000_000)
        let i = { (text: String) in "\u{2068}\(text)\u{2069}" }
        #expect(
            shortfall.message(L10n(.en))
                == "To add “\(i("talk.mp4"))”, Studio needs \(i("40.5 GB")) of free space, and this device has "
                + "\(i("3.1 GB")) free. Free up space, then try again.")
        #expect(
            shortfall.message(L10n(.ar))
                == "لإضافة «\(i("talk.mp4"))» يحتاج الاستوديو إلى \(i("٤٠٫٥ غيغابايت")) من المساحة الفارغة، "
                + "والمتاح في هذا الجهاز \(i("٣٫١ غيغابايت")) فقط. أفرغ بعض المساحة ثم حاول مرة أخرى.")
        #expect(L10n(.ar)("studio.upload.noRoom.title") == "لا توجد مساحة كافية على هذا الجهاز")
    }

    #if os(iOS)
        @Test func aPhotosVideoThatDoesNotFitIsNotCopied() throws {
            let url = try source()
            defer { try? FileManager.default.removeItem(at: url) }
            let movie = try PickedMovie.copy(url, freeBytes: { _ in 0 })
            #expect(movie.url == nil)
            #expect(movie.noRoom?.needed == 3 * 1024 * 1024 + StagingSpace.margin)
            #expect(movie.noRoom?.fileName == url.lastPathComponent)
        }

        @Test func aPhotosVideoThatFitsIsCopied() throws {
            let url = try source()
            defer { try? FileManager.default.removeItem(at: url) }
            let movie = try PickedMovie.copy(url, freeBytes: { _ in 100 * Self.gigabyte })
            let copy = try #require(movie.url)
            defer { try? FileManager.default.removeItem(at: copy) }
            #expect(movie.noRoom == nil)
            #expect(StagingSpace.fileSize(at: copy) == 3 * 1024 * 1024)
        }
    #endif
}
