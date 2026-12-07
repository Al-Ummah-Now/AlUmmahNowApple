import AUNCoreBridge
import Foundation
import Testing

@testable import AUNCoreKit

struct CoreOfflineDownloadStoreTests {
    @Test func opensRustAunDownloadsStoreAndAdvancesRevocationsCursor() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aun-core-dl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let store = try CoreOfflineDownloadStore(rootURL: dir)
            #expect(try store.revocationsCursor() == 0)
            #expect(try store.hasLocalDownloads() == false)

            let removed = try store.applyRevocations([DownloadRevocationEntry(seq: 12, videoId: "vid_x")], newCursor: 12)
            #expect(removed == 0)
            #expect(try store.revocationsCursor() == 12)
        }

        // Reload from disk after releasing the exclusive lock proves Rust manifest persisted the revocations cursor.
        let reloaded = try CoreOfflineDownloadStore(rootURL: dir)
        #expect(try reloaded.revocationsCursor() == 12)
    }
}
