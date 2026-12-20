import AUNDesign
import Foundation

/// A picked video that does not fit on the device: Studio keeps a copy of every picked video until it is uploaded,
/// and that copy needs the video's size plus [StagingSpace.margin] free.
struct NotEnoughSpace: Error, Equatable, Sendable {
    let fileName: String
    /// The video's size plus the margin.
    let needed: Int64
    let free: Int64

    /// "Not enough free space to add “talk.mp4”. It needs 40.5 GB and 3.1 GB is free. …"
    func message(_ l10n: L10n) -> String {
        l10n(
            "studio.upload.noRoom.body",
            DisplayFormat.isolate(fileName),
            DisplayFormat.isolate(DisplayFormat.fileSize(needed, l10n.language)),
            DisplayFormat.isolate(DisplayFormat.fileSize(free, l10n.language)))
    }
}

/// The free-space check before a picked video is copied into the app.
enum StagingSpace {
    /// Room left for the system and the rest of the app after the copy: a full phone stops working well.
    static let margin: Int64 = 500_000_000

    /// Nil when a copy of [size] bytes fits in [free] with the margin to spare.
    static func shortfall(fileName: String, size: Int64, free: Int64) -> NotEnoughSpace? {
        let needed = size + margin
        return free < needed ? NotEnoughSpace(fileName: fileName, needed: needed, free: max(free, 0)) : nil
    }

    /// Free bytes on the volume of [url] (which must exist), as iOS counts them for a file the person asked for:
    /// space the system would clear for it counts as free. Nil when the volume does not say.
    static func freeBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// The size of the file at [url], nil when it can't be read.
    static func fileSize(at url: URL) -> Int64? {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { return Int64(size) }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// True when [error], or an error under it, says the disk is full.
    static func isOutOfSpace(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain && (error.code == Int(ENOSPC) || error.code == Int(EDQUOT)) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? any Error { return isOutOfSpace(underlying) }
        return false
    }
}
