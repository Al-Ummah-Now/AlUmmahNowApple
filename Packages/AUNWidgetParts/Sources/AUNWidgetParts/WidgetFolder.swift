import Foundation

/// The folder an app and its widget extension share, with one file of what the widgets show.
public struct WidgetFolder: Sendable {
    /// The Info.plist key with the App Group, in the app and in the extension.
    static let groupKey = "AUNWidgetsGroup"

    public let url: URL

    public init(url: URL) { self.url = url }

    /// The shared folder, or nil in a build that has none: one signed without the App Group, or without a team at all
    /// (there the Mac's group starts with a dot). The app then says nothing about widgets.
    public static func shared(bundle: Bundle = .main) -> WidgetFolder? {
        guard let group = bundle.object(forInfoDictionaryKey: groupKey) as? String, !group.isEmpty, !group.hasPrefix("."),
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return WidgetFolder(url: container.appending(path: "Library/Widgets", directoryHint: .isDirectory))
    }

    private var file: URL { url.appending(path: "snapshot.json") }

    /// Nil without a file, or with one this version cannot read.
    public func read<Snapshot: Decodable>(_ type: Snapshot.Type) -> Snapshot? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// Replaces the file in one step, so a widget never reads half of it.
    public func write(_ snapshot: some Encodable) throws {
        try make()
        #if os(iOS)
            // Readable on the Lock Screen, from the first unlock after a restart.
            let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
            let options: Data.WritingOptions = .atomic
        #endif
        try JSONEncoder().encode(snapshot).write(to: file, options: options)
    }

    /// Deletes everything in the folder, then leaves `snapshot`, which has no numbers in it.
    public func clear(leaving snapshot: some Encodable) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try write(snapshot)
    }

    /// Makes the folder, or one inside it, without a copy in any backup.
    public func make(_ name: String? = nil) throws {
        var folder = name.map { url.appending(path: $0, directoryHint: .isDirectory) } ?? url
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }
}
