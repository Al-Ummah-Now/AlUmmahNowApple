import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// "Upload again" goes on with what the server has only when it is of the same file.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct ReuploadSameFileTests {
    private func file(_ name: String = "khutbah.mp4") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try Data(repeating: 7, count: 1000).write(to: url)
        return url
    }

    private func queue(_ studio: ReuploadStudio, _ transfer: any TUSTransferring)
        -> UploadQueue
    {
        let store = UploadStore(url: FileManager.default.temporaryDirectory.appending(path: "r-\(UUID().uuidString).json"))
        let queue = UploadQueue(
            studio: studio, transfer: transfer, store: store, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    private func settle(_ queue: UploadQueue) async throws {
        for _ in 0..<200 {
            if !queue.jobs.contains(where: { $0.state == .waiting || $0.isActive }) { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("queue did not settle")
    }

    /// Uploads `file` into the failed video and returns what the server was asked. `name`, `size` and `hash` are what the
    /// server says of its earlier upload, `kept` what this device kept of it.
    private func again(
        _ file: URL, name: String? = nil, size: Int64? = 1000, hash: String? = nil, kept: UploadedFile? = nil
    ) async throws -> [String] {
        let transfer = RecordingTransfer()
        let queue = queue(ReuploadStudio(earlier: ("old", size), name: name, hash: hash), transfer)
        if let kept { queue.files.keep(kept, of: "old", account: "a1") }
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: file, ownsFile: false))
        model.upload(language: .en)
        try await settle(queue)
        #expect(queue.jobs.first?.state == .done)
        #expect(queue.jobs.first?.videoID == "v1")
        return transfer.log
    }

    @Test func theSameSizeAndNameContinuesWithoutAHash() async throws {
        #expect(try await again(try file(), name: "khutbah.mp4") == ["offset:old"])
        // A name from a Mac can be written with other code points.
        #expect(try await again(try file("e\u{301}.mp4"), name: "\u{e9}.mp4") == ["offset:old"])
    }

    @Test func theSameSizeWithAnotherNameAndNoHashStartsFromZero() async throws {
        #expect(try await again(try file("holiday.mp4"), name: "khutbah.mp4") == ["create:v1"])
    }

    @Test func nothingKnownOfTheFileOrAnotherSizeStartsFromZero() async throws {
        #expect(try await again(try file()) == ["create:v1"])
        #expect(try await again(try file(), name: "khutbah.mp4", size: 999) == ["create:v1"])
        let kept = UploadedFile(name: "khutbah.mp4", size: 999)
        #expect(try await again(try file(), name: "khutbah.mp4", size: nil, kept: kept) == ["create:v1"])
    }

    @Test func aRenamedFileWithTheSameHashContinues() async throws {
        let renamed = try file("renamed.mp4")
        let hash = try #require(UploadFingerprint.hash(of: renamed, size: 1000))
        #expect(try await again(renamed, name: "khutbah.mp4", hash: hash) == ["offset:old"])
        let kept = UploadedFile(name: "khutbah.mp4", size: 1000, hash: hash)
        #expect(try await again(renamed, name: "khutbah.mp4", kept: kept) == ["offset:old"])
        #expect(try await again(renamed, kept: kept) == ["offset:old"])
    }

    @Test func theSameSizeAndNameWithAnotherHashStartsFromZero() async throws {
        #expect(try await again(try file(), name: "khutbah.mp4", hash: "another") == ["create:v1"])
        let kept = UploadedFile(name: "khutbah.mp4", size: 1000, hash: "another")
        #expect(try await again(try file(), name: "khutbah.mp4", kept: kept) == ["create:v1"])
    }

    /// The server found the upload by the file's fingerprint, which vouches for it only where nothing else is known.
    @Test func anUploadFoundByTheFingerprintIsTakenFromAServerWithoutNames() {
        let file = UploadedFile(name: "a.mp4", size: 10, hash: "h")
        var ticket = UploadTicket(videoID: "v", tusSessionID: "s", chunkSize: 1, tusUploadID: "old")
        func isSame(_ kept: UploadedFile? = nil, isFound: Bool = true) -> Bool {
            UploadQueue.isSame(file, as: ticket, kept: kept, isFound: isFound)
        }
        #expect(isSame())
        #expect(!isSame(isFound: false))
        #expect(!isSame(UploadedFile(name: "a.mp4", size: 10, hash: "x")))
        ticket.tusUploadFileName = "b.mp4"
        #expect(!isSame())
        ticket.tusUploadFileHash = "h"
        #expect(isSame(UploadedFile(name: "a.mp4", size: 10, hash: "x")), "the server knows best")
    }

    /// The hash outlives the row, and belongs to the newest upload: the first file is another file to it.
    @Test func theHashIsKeptWhenAnUploadBeginsUntilTheAccountLeaves() async throws {
        let queue = queue(ReuploadStudio(), RecordingTransfer())
        let source = try file()
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: source, ownsFile: false))
        model.upload(language: .en)
        try await settle(queue)
        queue.clearFinished(for: "a1")
        #expect(queue.jobs.isEmpty)
        let hash = UploadFingerprint.hash(of: source, size: 1000)
        #expect(queue.files.file(of: "fresh") == UploadedFile(name: "khutbah.mp4", size: 1000, hash: hash))
        #expect(queue.discardJobs(of: "a1"))
        #expect(queue.files.file(of: "fresh") == nil)
    }
}
