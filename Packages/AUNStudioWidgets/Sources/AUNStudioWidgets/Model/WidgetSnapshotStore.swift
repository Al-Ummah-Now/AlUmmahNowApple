import AUNCoreBridge
import AUNWidgetParts
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The folder the app and its widget extension share: one file with the numbers, and small copies of the thumbnails.
public struct WidgetSnapshotStore: Sendable {
    private let shared: WidgetFolder
    public var folder: URL { shared.url }

    public init(folder: URL) { shared = WidgetFolder(url: folder) }

    /// Nil in a build without the shared folder (`WidgetFolder.shared`).
    public static func shared(bundle: Bundle = .main) -> WidgetSnapshotStore? {
        WidgetFolder.shared(bundle: bundle).map { WidgetSnapshotStore(folder: $0.url) }
    }

    private var artFolder: URL { folder.appending(path: "art", directoryHint: .isDirectory) }

    public func read() -> WidgetSnapshot? {
        shared.read(WidgetSnapshot.self).flatMap { $0.version == WidgetSnapshot.currentVersion ? $0 : nil }
    }

    /// Replaces the numbers, and drops pictures nothing shows any more.
    public func write(_ snapshot: WidgetSnapshot) throws {
        try shared.write(snapshot)
        let used = snapshot.channels.reduce(into: Set<String>()) { $0.formUnion($1.artNames) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: artFolder.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: artFolder.appending(path: name))
        }
    }

    /// Deletes everything that was saved, then leaves `snapshot`, which has no numbers in it.
    public func clear(leaving snapshot: WidgetSnapshot) throws { try shared.clear(leaving: snapshot) }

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
        try shared.make()
        try shared.make("art")
        try (output as Data).write(to: artURL(name), options: .atomic)
        return true
    }
}
