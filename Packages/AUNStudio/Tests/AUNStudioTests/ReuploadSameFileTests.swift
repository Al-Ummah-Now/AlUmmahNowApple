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

    /// Uploads `file` into the failed video, whose first file had the name `original`, and returns what the server was asked.
    private func again(
        _ file: URL, original: String?, kept: String? = nil, serverSize: Int64? = 1000
    ) async throws -> [String] {
        let transfer = RecordingTransfer()
        let queue = queue(ReuploadStudio(earlier: ("old", serverSize)), transfer)
        queue.files.keep(kept, of: "old", account: "a1")
        let model = ReuploadModel(
            video: reuploadVideo("x", original: original), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: file, ownsFile: false))
        model.upload(language: .en)
        try await settle(queue)
        #expect(queue.jobs.first?.state == .done)
        #expect(queue.jobs.first?.videoID == "v1")
        return transfer.log
    }

    @Test func theSameSizeAndNameContinuesWithoutAHash() async throws {
        #expect(try await again(try file(), original: "khutbah.mp4") == ["offset:old"])
    }

    @Test func theSameSizeWithAnotherNameAndNoHashStartsFromZero() async throws {
        #expect(try await again(try file("holiday.mp4"), original: "khutbah.mp4") == ["create:v1"])
    }

    @Test func noOriginalNameOrSizeAndNoHashStartsFromZero() async throws {
        #expect(try await again(try file(), original: nil) == ["create:v1"])
        #expect(try await again(try file(), original: "khutbah.mp4", serverSize: nil) == ["create:v1"])
    }

    @Test func aRenamedFileWithTheSameHashContinues() async throws {
        let renamed = try file("renamed.mp4")
        let hash = UploadFingerprint.hash(of: renamed, size: 1000)
        #expect(try await again(renamed, original: "khutbah.mp4", kept: hash) == ["offset:old"])
        #expect(try await again(renamed, original: nil, kept: hash) == ["offset:old"])
    }

    @Test func theSameSizeAndNameWithAnotherHashStartsFromZero() async throws {
        #expect(try await again(try file(), original: "khutbah.mp4", kept: "another") == ["create:v1"])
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
        #expect(queue.files.hash(of: "fresh") == UploadFingerprint.hash(of: source, size: 1000))
        #expect(queue.discardJobs(of: "a1"))
        #expect(queue.files.hash(of: "fresh") == nil)
    }
}
