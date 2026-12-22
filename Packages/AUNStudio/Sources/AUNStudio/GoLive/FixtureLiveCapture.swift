import AUNCoreBridge
import AUNDesign
import SwiftUI

extension LiveCapture {
    /// A stand-in for the camera, for UI tests and screenshots: a drawn picture, and segments that go nowhere.
    /// `-AUNFixtureLiveCamera denied` refuses access; `-AUNFixtureLiveConnection weak` sends too slowly.
    public static func fixture() -> LiveCapture {
        let defaults = UserDefaults.standard
        let camera = FixtureLiveCamera(isDenied: defaults.string(forKey: "AUNFixtureLiveCamera") == "denied")
        let weak = defaults.string(forKey: "AUNFixtureLiveConnection") == "weak"
        var capture = LiveCapture(source: camera, controls: camera, preview: AnyView(FixtureLiveScene()))
        capture.makeBroadcaster = { service in
            LiveBroadcaster(
                source: camera, service: service, edge: FixtureLiveEdge(isSlow: weak), numbers: FixtureLiveNumbers(),
                makeEncoder: { _, output in FixtureLiveEncoder(isSlow: weak, output: output) })
        }
        capture.fixedElapsed = 754
        return capture
    }
}

private final class FixtureLiveCamera: LiveFrameSource, LiveCaptureControls, @unchecked Sendable {
    private let isDenied: Bool
    private let lock = NSLock()
    private var chosen = "back"
    private var isLit = false

    init(isDenied: Bool) { self.isDenied = isDenied }

    private static func pick(_ en: String, _ ar: String) -> String { FixtureLibrary.prefersArabic() ? ar : en }

    private var devices: [LiveDevice] {
        #if os(macOS)
            [LiveDevice(id: "back", name: Self.pick("Built-in camera", "الكاميرا المدمجة"))]
        #else
            [
                LiveDevice(id: "back", name: Self.pick("Back camera", "الكاميرا الخلفية")),
                LiveDevice(id: "front", name: Self.pick("Front camera", "الكاميرا الأمامية")),
            ]
        #endif
    }

    func start(events: @escaping @Sendable (LiveSourceEvent) -> Void) async throws {
        if isDenied { throw LiveSourceFailure.cameraDenied }
    }
    func stop() async {}
    func lockOrientation() async -> Bool { true }
    func cameras() async -> [LiveDevice] { devices }
    func microphones() async -> [LiveDevice] {
        #if os(macOS)
            [LiveDevice(id: "mic", name: Self.pick("Built-in microphone", "الميكروفون المدمج"))]
        #else
            let isPad = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad }
            return [LiveDevice(id: "mic", name: isPad ? Self.pick("iPad", "الآيباد") : Self.pick("Phone", "الهاتف"))]
        #endif
    }
    func currentCamera() async -> LiveDevice? { devices.first { $0.id == lock.withLock { chosen } } }
    func select(camera id: String) async throws { lock.withLock { chosen = id } }
    func select(microphone id: String) async throws {}

    func currentMicrophone() async -> LiveDevice? { await microphones().first }
    func hasLight() async -> Bool {
        #if os(macOS)
            false
        #else
            lock.withLock { chosen } == "back"
        #endif
    }
    func setLight(_ on: Bool) async -> Bool {
        lock.withLock {
            isLit = on
            return isLit
        }
    }
    func soundLevel() -> Double { 0.6 }
}

private final class FixtureLiveEncoder: LiveEncoding, @unchecked Sendable {
    private let task: Task<Void, Never>
    var droppedFrames: Int { 0 }

    init(isSlow: Bool, output: @escaping @Sendable (LiveEncoderOutput) -> Void) {
        // A slow connection: every segment takes longer to send than it lasts.
        let duration = isSlow ? 0.1 : 2.0
        task = Task {
            output(.initialization(run: 0, Data([0])))
            while !Task.isCancelled {
                output(.segment(run: 0, Data([1]), duration: duration, date: Date(), bitrate: LiveFormat.maxBitrate))
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    deinit { task.cancel() }

    func append(video sample: LiveSample) {}
    func append(audio sample: LiveSample) {}
    func setBitrate(_ bitrate: Int) {}
    func setMuted(_ muted: Bool) {}
    func interrupt() {}
    func finish() async { task.cancel() }
}

private struct FixtureLiveEdge: LiveEdgeSending {
    let isSlow: Bool

    func put(_ data: Data, to url: URL, contentType: String) async throws -> (status: Int, body: Data) {
        if isSlow { try await Task.sleep(for: .milliseconds(200)) }
        return (201, Data())
    }
}

private struct FixtureLiveNumbers: LiveNumberStoring {
    func numbers(session: String) -> LiveNumbers? { nil }
    func save(_ numbers: LiveNumbers, session: String) {}
}

/// An arch and a lantern above a floor in shade, drawn from the theme's colours: it stands where the camera's picture would.
private struct FixtureLiveScene: View {
    @Environment(\.fanous) private var theme

    var body: some View {
        let colors = theme.colors
        let glow = Color(colors.motif)
        Canvas { canvas, size in
            let all = CGRect(origin: .zero, size: size)
            let unit = min(size.width, size.height)
            let middle = CGPoint(x: size.width / 2, y: size.height * 0.36)
            canvas.fill(Path(all), with: .color(Color(colors.heroStart)))
            canvas.fill(
                Path(all),
                with: .radialGradient(
                    Gradient(colors: [glow.opacity(0.55), .clear]), center: middle, startRadius: 0, endRadius: unit * 0.75))
            let width = unit * 0.56
            let top = middle.y - unit * 0.42
            var arch = Path()
            arch.move(to: CGPoint(x: middle.x - width / 2, y: size.height))
            arch.addLine(to: CGPoint(x: middle.x - width / 2, y: top + width * 0.6))
            arch.addQuadCurve(
                to: CGPoint(x: middle.x, y: top), control: CGPoint(x: middle.x - width / 2, y: top + width * 0.2))
            arch.addQuadCurve(
                to: CGPoint(x: middle.x + width / 2, y: top + width * 0.6),
                control: CGPoint(x: middle.x + width / 2, y: top + width * 0.2))
            arch.addLine(to: CGPoint(x: middle.x + width / 2, y: size.height))
            canvas.stroke(arch, with: .color(glow.opacity(0.7)), lineWidth: unit * 0.015)
            let lantern = CGRect(x: middle.x - unit * 0.06, y: middle.y - unit * 0.09, width: unit * 0.12, height: unit * 0.2)
            canvas.fill(Path(ellipseIn: lantern), with: .color(glow))
            let shade = Color(colors.heroStart)
            canvas.fill(
                Path(all),
                with: .linearGradient(
                    Gradient(colors: [shade.opacity(0), shade]), startPoint: CGPoint(x: 0, y: size.height * 0.5),
                    endPoint: CGPoint(x: 0, y: size.height)))
        }
        .accessibilityHidden(true)
    }
}
