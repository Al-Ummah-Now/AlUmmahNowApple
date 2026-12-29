import Foundation

/// Which file each upload on the server holds the bytes of, kept after the upload left the list: chosen again later, only
/// that same file goes on with it.
struct UploadFileMemory {
    private struct Entry: Codable {
        var upload: String
        var account: String
        var file: String
    }

    private static let key = "AUNStudioUploadFiles"
    private static let most = 200
    let defaults: UserDefaults

    private var entries: [Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// The content hash of the upload's file; nil when this device does not know it.
    func hash(of upload: String) -> String? { entries.last { $0.upload == upload }?.file }

    func keep(_ hash: String?, of upload: String, account: String) {
        guard let hash, self.hash(of: upload) != hash else { return }
        let others = entries.filter { $0.upload != upload }.suffix(Self.most - 1)
        save(others + [Entry(upload: upload, account: account, file: hash)])
    }

    /// The account's data leaves this device.
    func forget(account: String) {
        let all = entries
        let others = all.filter { $0.account != account }
        if others.count < all.count { save(others) }
    }

    private func save(_ entries: [Entry]) { defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key) }
}
