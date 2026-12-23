import AUNCoreBridge
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The folder the app and its widget extension share: one file with the numbers, and small copies of the thumbnails.
public struct WidgetSnapshotStore: Sendable {
    /// The Info.plist key with the App Group, in the app and in the extension.
    static let groupKey = "AUNWidgetsGroup"

    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// The shared folder, or nil in a build that has none: one signed without the App Group, or without a team at all
    /// (there the Mac's group starts with a dot). The app then says nothing about widgets.
    public static func shared(bundle: Bundle = .main) -> WidgetSnapshotStore? {
        guard let group = bundle.object(forInfoDictionaryKey: groupKey) as? String, !group.isEmpty, !group.hasPrefix("."),
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return WidgetSnapshotStore(folder: container.appending(path: "Library/Widgets", directoryHint: .isDirectory))
    }

    private var file: URL { folder.appending(path: "snapshot.json") }
    private var artFolder: URL { folder.appending(path: "art", directoryHint: .isDirectory) }

    public func read() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: file),
            let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
            snapshot.version == WidgetSnapshot.currentVersion
        else { return nil }
        return snapshot
    }

    /// Replaces the file in one step, so a widget never reads half of it, and drops pictures nothing shows any more.
    public func write(_ snapshot: WidgetSnapshot) throws {
        try makeFolder(folder)
        #if os(iOS)
            // Readable on the Lock Screen, from the first unlock after a restart.
            let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
            let options: Data.WritingOptions = .atomic
        #endif
        try JSONEncoder().encode(snapshot).write(to: file, options: options)
        let used = snapshot.channels.reduce(into: Set<String>()) { $0.formUnion($1.artNames) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: artFolder.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: artFolder.appending(path: name))
        }
    }

    /// Deletes everything that was saved, then leaves `snapshot`, which has no numbers in it.
    public func clear(leaving snapshot: WidgetSnapshot) throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try write(snapshot)
    }

    private func makeFolder(_ url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: Pictures

    /// The longest side of a saved thumbnail in pixels: a widget has about 30 MB for everything it draws.
    static let artPixels = 640
    /// The same for a channel's picture, which is drawn as a small circle.
    static let picturePixels = 160

    /// The file name for a thumbnail's address.
    static func artName(_ url: URL) -> String {
        // The name of a file, not a number to read.
        // swiftlint:disable:next display_format
        SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    public func artURL(_ name: String) -> URL { artFolder.appending(path: name) }

    /// The saved file of the picture at `url`, if there is one.
    public func savedArt(_ url: URL) -> String? {
        let name = Self.artName(url)
        return hasArt(name) ? name : nil
    }

    func hasArt(_ name: String) -> Bool { FileManager.default.fileExists(atPath: artURL(name).path) }

    /// Saves a small copy of a picture. False when the data is no picture.
    func saveArt(_ data: Data, name: String, pixels: Int = artPixels) throws -> Bool {
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { return false }
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return false }
        try makeFolder(folder)
        try makeFolder(artFolder)
        try (output as Data).write(to: artURL(name), options: .atomic)
        return true
    }
}
