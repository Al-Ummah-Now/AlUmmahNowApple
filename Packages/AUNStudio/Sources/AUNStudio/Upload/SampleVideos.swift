import AUNCoreBridge
import AVFoundation
import Foundation

/// Small real MP4 files for UI tests (`-AUNSampleVideos <count>`), so a test never drives the system pickers.
public enum SampleVideos {
    public static func requestedCount(defaults: UserDefaults = .standard) -> Int {
        max(0, min(5, defaults.integer(forKey: "AUNSampleVideos")))
    }

    /// Titles a creator might give, in the app's language, so screenshots show real names (the title pattern is
    /// `{{filename}}`).
    static func names(language: AppLanguage) -> [String] {
        language == .ar
            ? ["مقدمة في التفسير", "خطبة الجمعة", "من السيرة النبوية", "أساسيات التجويد", "تذكرة رمضان"]
            : ["Introduction to Tafsir", "Friday khutbah", "From the Seerah", "Tajweed basics", "Ramadan reminder"]
    }

    /// Writes `count` H.264 clips (`seconds` long each, one second by default) into the app's upload folder.
    public static func make(count: Int, language: AppLanguage = .en, seconds: [Int] = []) async -> [URL] {
        let names = names(language: language)
        var urls: [URL] = []
        for index in 0..<count {
            let url = UploadStore.filesDirectory.appending(
                path: "sample-\(UUID().uuidString.prefix(8))/\(names[index % names.count]).mp4")
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let length = index < seconds.count ? max(1, seconds[index]) : 1
                try await write(url, shade: UInt8(40 + index * 50), seconds: length)
                urls.append(url)
            } catch {
                AUNLog.studio.error("Sample video failed: \(error)")
            }
        }
        return urls
    }

    private static func write(_ url: URL, shade: UInt8, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(30 * seconds) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(shade) &+ Int32(frame % 30), CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
