import AUNCoreBridge
import AVFoundation

/// Reads a part of a sound or video the app fetches itself, because its address needs the person's token.
public typealias MediaReader = @Sendable (Range<Int>) async throws -> MediaPart

/// Hands AVFoundation the parts it asks for, from a ``MediaReader``. They pass through memory only: there is no file
/// and no address the system could fetch, cache or send to another screen.
@MainActor
final class MediaPartLoader: NSObject, AVAssetResourceLoaderDelegate {
    /// How much is read at a time.
    nonisolated static let step = 512 * 1024

    private let read: MediaReader
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(read: @escaping MediaReader) { self.read = read }

    /// The asset asks this loader, and nothing else, for its bytes. It does not keep the loader alive.
    func asset(_ url: URL) -> AVURLAsset {
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }

    func cancel() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }

    nonisolated func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        // The delegate's queue is the main one.
        nonisolated(unsafe) let request = request
        MainActor.assumeIsolated { answer(request) }
        return true
    }

    nonisolated func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest
    ) {
        let id = ObjectIdentifier(request)
        MainActor.assumeIsolated { tasks.removeValue(forKey: id)?.cancel() }
    }

    private func answer(_ request: AVAssetResourceLoadingRequest) {
        let id = ObjectIdentifier(request)
        tasks[id] = Task {
            do {
                try await fill(request)
                if !Task.isCancelled { request.finishLoading() }
            } catch {
                if !Task.isCancelled {
                    AUNLog.player.error("A part of the media could not be read: \(type(of: error))")
                    request.finishLoading(with: error)
                }
            }
            if !Task.isCancelled { tasks[id] = nil }
        }
    }

    private func fill(_ request: AVAssetResourceLoadingRequest) async throws {
        var at = Int(request.dataRequest?.requestedOffset ?? 0)
        var end = at + (request.dataRequest?.requestedLength ?? 2)
        let toTheEnd = request.dataRequest?.requestsAllDataToEndOfResource ?? false
        repeat {
            let part = try await read(at..<(toTheEnd ? at + Self.step : min(end, at + Self.step)))
            guard !Task.isCancelled else { return }
            if let information = request.contentInformationRequest {
                information.contentType = AVFileType.mp4.rawValue
                information.contentLength = Int64(part.total)
                information.isByteRangeAccessSupported = true
            }
            end = toTheEnd ? part.total : min(end, part.total)
            guard !part.data.isEmpty || at >= end else { throw CoreError.decoding }
            request.dataRequest?.respond(with: part.data)
            at += part.data.count
        } while at < end
    }
}
