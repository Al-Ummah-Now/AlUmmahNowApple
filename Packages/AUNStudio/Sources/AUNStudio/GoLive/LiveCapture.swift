import AUNCoreBridge
import SwiftUI

/// What a page can do with the camera besides filming.
public protocol LiveCaptureControls: AnyObject, Sendable {
    func currentMicrophone() async -> LiveDevice?
    /// The camera in use has a light.
    func hasLight() async -> Bool
    /// Whether the light is on afterwards.
    func setLight(_ on: Bool) async -> Bool
    /// How loud the microphone is now, 0 to 1.
    func soundLevel() -> Double
}

/// The camera, its preview and what sends its picture. The app gives Studio one through `\.liveCapture`: the camera is
/// not linked here, because the Admin apps link this module too and never film.
@MainActor
public struct LiveCapture {
    let source: any LiveFrameSource
    let controls: any LiveCaptureControls
    let preview: AnyView
    var makeBroadcaster: @MainActor (any LiveBroadcastServicing) -> LiveBroadcaster
    /// Fixtures only: a clock that stands still, for screenshots.
    var fixedElapsed: TimeInterval?

    public init(source: any LiveFrameSource, controls: any LiveCaptureControls, preview: AnyView) {
        self.source = source
        self.controls = controls
        self.preview = preview
        makeBroadcaster = { LiveBroadcaster(source: source, service: $0) }
    }
}

public typealias LiveCaptureFactory = @MainActor @Sendable () -> LiveCapture

extension EnvironmentValues {
    /// nil in an app without a camera: only another encoder can be used.
    @Entry public var liveCapture: LiveCaptureFactory?
}
