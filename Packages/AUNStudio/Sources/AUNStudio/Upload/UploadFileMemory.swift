import Foundation

/// The file of an upload, as far as it tells two files apart.
struct UploadedFile: Codable, Equatable {
    /// As `UploadJob.sentName`.
    var name: String
    var size: Int64
    /// `UploadFingerprint.hash`; nil when it could not be read.
    var hash: String?
}

/// Which file each upload on the server holds the bytes of, kept after the upload left the list: chosen again later, only
/// that same file goes on with it, also with a server that does not name the file.
struct UploadFileMemory {
    private struct Entry: Codable {
        var upload: String
        var account: String
        var file: UploadedFile
    }

    private static let key = "AUNStudioUploadFiles"
    private static let most = 200
    let defaults: UserDefaults

    private var entries: [Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// The upload's file; nil when this device does not know it.
    func file(of upload: String) -> UploadedFile? { entries.last { $0.upload == upload }?.file }

    func keep(_ file: UploadedFile, of upload: String, account: String) {
        guard self.file(of: upload) != file else { return }
        let others = entries.filter { $0.upload != upload }.suffix(Self.most - 1)
        save(others + [Entry(upload: upload, account: account, file: file)])
    }

    /// The account's data leaves this device.
    func forget(account: String) {
        let all = entries
        let others = all.filter { $0.account != account }
        if others.count < all.count { save(others) }
    }

    private func save(_ entries: [Entry]) { defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key) }
}
