import CoreMedia
import Foundation

/// A frame or a stretch of sound. Sample buffers are not changed after capture, so they may cross threads.
public struct LiveSample: @unchecked Sendable {
    public let buffer: CMSampleBuffer
    public init(_ buffer: CMSampleBuffer) { self.buffer = buffer }
}

/// Why picture and sound stopped for now. The stream stays on air and goes on by itself.
public enum LiveInterruption: Equatable, Sendable {
    /// The app left the screen (iPhone and iPad).
    case appInBackground
    /// A call, or another app, has the camera or the microphone.
    case inUseElsewhere
    /// The camera was unplugged, or the system stopped it (heat, several apps on screen).
    case cameraUnavailable
}

public enum LiveSourceFailure: Error, Equatable, Sendable {
    case cameraDenied
    case microphoneDenied
    case noCamera
    /// The capture system refused to start; the system's error code.
    case system(Int)
}

public enum LiveSourceEvent: Sendable {
    case video(LiveSample)
    case audio(LiveSample)
    case interrupted(LiveInterruption)
    case resumed
    case failed(LiveSourceFailure)
}

public struct LiveDevice: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Where the picture and sound come from: the device's camera (`LiveCamera`), or a synthetic one in tests.
public protocol LiveFrameSource: AnyObject, Sendable {
    /// Asks for camera and microphone access when needed, then delivers until `stop`. `events` is called on the
    /// source's own threads, in order.
    func start(events: @escaping @Sendable (LiveSourceEvent) -> Void) async throws
    func stop() async
    /// Fixes how the picture is turned for the whole stream, from how the device is held now. True when upright.
    func lockOrientation() async -> Bool
    func cameras() async -> [LiveDevice]
    func microphones() async -> [LiveDevice]
    func currentCamera() async -> LiveDevice?
    func select(camera id: String) async throws
    func select(microphone id: String) async throws
}
