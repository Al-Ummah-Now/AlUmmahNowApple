#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNStudio
    @preconcurrency import AVFoundation

    /// The device's camera and microphone. `session` is for the preview layer.
    public final class LiveCamera: NSObject, LiveFrameSource, @unchecked Sendable {
        public let session = AVCaptureSession()

        /// Everything below is used on this queue only.
        private let queue = DispatchQueue(label: "aun.live.camera", qos: .userInitiated)
        private let media = DispatchQueue(label: "aun.live.capture", qos: .userInteractive)
        private let videoOutput = AVCaptureVideoDataOutput()
        private let audioOutput = AVCaptureAudioDataOutput()
        private var videoInput: AVCaptureDeviceInput?
        private var audioInput: AVCaptureDeviceInput?
        private var observers: [any NSObjectProtocol] = []
        /// nil until the stream starts; the picture's size is fixed from then on.
        private var isUpright: Bool?
        /// The camera that was unplugged on air: it is taken again when it comes back.
        private var lostCamera: String?

        private let lock = NSLock()
        private var handler: (@Sendable (LiveSourceEvent) -> Void)?
        private var level = 0.0
        private var onCamera: (@Sendable (String?) -> Void)?

        public override init() { super.init() }

        private func emit(_ event: LiveSourceEvent) { lock.withLock { handler }?(event) }

        private func onQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { continuation.resume(with: Result { try body() }) }
            }
        }

        // MARK: LiveFrameSource

        public func start(events: @escaping @Sendable (LiveSourceEvent) -> Void) async throws {
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw LiveSourceFailure.cameraDenied }
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw LiveSourceFailure.microphoneDenied }
            try await onQueue { [self] in
                guard !session.isRunning else { return }
                lock.withLock { handler = events }
                try configure()
                observe()
                session.startRunning()
                guard session.isRunning else { throw LiveSourceFailure.system(0) }
            }
        }

        public func stop() async {
            try? await onQueue { [self] in
                lock.withLock { handler = nil }
                observers.forEach(NotificationCenter.default.removeObserver)
                observers = []
                isUpright = nil
                lostCamera = nil
                session.stopRunning()
            }
        }

        public func lockOrientation() async -> Bool {
            let result = try? await onQueue { [self] in
                isUpright = Self.isUpright(levelAngle)
                turn()
                return isUpright ?? false
            }
            return result ?? false
        }

        public func cameras() async -> [LiveDevice] { Self.videoDevices.map(Self.describe) }
        public func microphones() async -> [LiveDevice] {
            AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
                .devices.map(Self.describe)
        }

        public func currentCamera() async -> LiveDevice? {
            try? await onQueue { [self] in videoInput.map { Self.describe($0.device) } }
        }

        public func select(camera id: String) async throws {
            try await onQueue { [self] in
                guard let device = Self.videoDevices.first(where: { $0.uniqueID == id }) else { throw LiveSourceFailure.noCamera }
                try use(camera: device)
            }
        }

        public func select(microphone id: String) async throws {
            try await onQueue { [self] in
                guard let device = AVCaptureDevice(uniqueID: id) else { throw LiveSourceFailure.system(0) }
                try use(microphone: device)
            }
        }

        /// Tells the preview which camera is in use, now and after every change.
        func follow(_ body: @escaping @Sendable (_ cameraID: String?) -> Void) {
            lock.withLock { onCamera = body }
            queue.async { [self] in body(videoInput?.device.uniqueID) }
        }

        // MARK: Devices

        /// Front and back on a phone; on an iPad and a Mac also cameras that are plugged in.
        private static var videoDevices: [AVCaptureDevice] {
            AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified
            ).devices
        }

        private static func describe(_ device: AVCaptureDevice) -> LiveDevice {
            LiveDevice(id: device.uniqueID, name: device.localizedName)
        }

        private func configure() throws {
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
            videoOutput.setSampleBufferDelegate(self, queue: media)
            audioOutput.setSampleBufferDelegate(self, queue: media)
            for output in [videoOutput, audioOutput] as [AVCaptureOutput] where !session.outputs.contains(output) {
                guard session.canAddOutput(output) else { throw LiveSourceFailure.system(0) }
                session.addOutput(output)
            }
            if videoInput == nil {
                guard let camera = AVCaptureDevice.default(for: .video) ?? Self.videoDevices.first else {
                    throw LiveSourceFailure.noCamera
                }
                try use(camera: camera)
            }
            // Without a microphone the stream has silence.
            if audioInput == nil, let microphone = AVCaptureDevice.default(for: .audio) { try use(microphone: microphone) }
        }

        private func use(camera device: AVCaptureDevice) throws {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            let previous = videoInput
            if let previous { session.removeInput(previous) }
            // The new camera may not have the last one's preset.
            session.sessionPreset = .high
            guard session.canAddInput(input) else {
                if let previous, session.canAddInput(previous) { session.addInput(previous) }
                if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                throw LiveSourceFailure.system(0)
            }
            session.addInput(input)
            videoInput = input
            lock.withLock { onCamera }?(device.uniqueID)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            setFrameRate(device)
            turn()
            if lostCamera != nil {
                lostCamera = nil
                emit(.resumed)
            }
        }

        private func use(microphone device: AVCaptureDevice) throws {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            let previous = audioInput
            if let previous { session.removeInput(previous) }
            guard session.canAddInput(input) else {
                if let previous, session.canAddInput(previous) { session.addInput(previous) }
                throw LiveSourceFailure.system(0)
            }
            session.addInput(input)
            audioInput = input
        }

        /// 30 frames a second, also in low light. A camera that cannot do 30 keeps its own rate.
        private func setFrameRate(_ device: AVCaptureDevice) {
            let duration = CMTime(value: 1, timescale: 30)
            let fits = device.activeFormat.videoSupportedFrameRateRanges.contains {
                $0.minFrameDuration <= duration && duration <= $0.maxFrameDuration
            }
            guard fits, (try? device.lockForConfiguration()) != nil else { return }
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        }

        // MARK: Orientation

        /// How far the camera's picture has to turn to be level, as the device is held now.
        private var levelAngle: CGFloat {
            #if os(iOS)
                guard let device = videoInput?.device else { return 0 }
                return AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                    .videoRotationAngleForHorizonLevelCapture
            #else
                return 0
            #endif
        }

        static func isUpright(_ angle: CGFloat) -> Bool { angle == 90 || angle == 270 }

        /// On air the picture keeps the stream's shape: a camera chosen while the device is held the other way is not turned
        /// against it.
        private func turn() {
            guard let isUpright, let connection = videoOutput.connection(with: .video) else { return }
            let level = levelAngle
            let angle = Self.isUpright(level) == isUpright ? level : (isUpright ? 90 : 0)
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }

        // MARK: Interruptions

        private func observe() {
            let center = NotificationCenter.default
            func on(_ name: Notification.Name, _ object: Any?, _ body: @escaping @Sendable (Notification) -> Void) {
                observers.append(center.addObserver(forName: name, object: object, queue: nil, using: body))
            }
            on(AVCaptureSession.wasInterruptedNotification, session) { [weak self] note in
                self?.emit(.interrupted(Self.reason(note)))
            }
            on(AVCaptureSession.interruptionEndedNotification, session) { [weak self] _ in self?.emit(.resumed) }
            on(AVCaptureSession.runtimeErrorNotification, session) { [weak self] note in
                let code = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.code ?? 0
                self?.restart(after: code)
            }
            on(AVCaptureDevice.wasDisconnectedNotification, nil) { [weak self] note in
                guard let id = (note.object as? AVCaptureDevice)?.uniqueID else { return }
                self?.disconnected(id)
            }
            on(AVCaptureDevice.wasConnectedNotification, nil) { [weak self] note in
                guard let id = (note.object as? AVCaptureDevice)?.uniqueID else { return }
                self?.connected(id)
            }
        }

        private static func reason(_ note: Notification) -> LiveInterruption {
            #if os(iOS)
                let value = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                switch value.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:)) {
                case .videoDeviceNotAvailableInBackground: return .appInBackground
                case .audioDeviceInUseByAnotherClient, .videoDeviceInUseByAnotherClient: return .inUseElsewhere
                default: return .cameraUnavailable
                }
            #else
                return .cameraUnavailable
            #endif
        }

        /// The system's media services restarted, or the session stopped on an error: start again once, or say it failed.
        private func restart(after code: Int) {
            queue.async { [self] in
                guard lock.withLock({ handler }) != nil, !session.isRunning else { return }
                AUNLog.studio.error("Live: capture stopped (\(code)), starting it again")
                session.startRunning()
                if !session.isRunning { emit(.failed(.system(code))) }
            }
        }

        private func disconnected(_ id: String) {
            queue.async { [self] in
                guard videoInput?.device.uniqueID == id else { return }
                lostCamera = id
                emit(.interrupted(.cameraUnavailable))
            }
        }

        private func connected(_ id: String) {
            queue.async { [self] in
                guard lostCamera == id, let device = AVCaptureDevice(uniqueID: id) else { return }
                do {
                    try use(camera: device)
                } catch {
                    AUNLog.studio.error("Live: the camera came back but did not start: \((error as NSError).code)")
                }
            }
        }
    }

    extension LiveCamera: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
        public func captureOutput(
            _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
        ) {
            if output === audioOutput, let power = connection.audioChannels.first?.averagePowerLevel {
                lock.withLock { level = Self.level(decibels: power) }
            }
            let sample = LiveSample(sampleBuffer)
            emit(output === videoOutput ? .video(sample) : .audio(sample))
        }
    }

    extension LiveCamera: LiveCaptureControls {
        public func currentMicrophone() async -> LiveDevice? {
            try? await onQueue { [self] in audioInput.map { Self.describe($0.device) } }
        }

        public func hasLight() async -> Bool {
            (try? await onQueue { [self] in videoInput?.device.hasTorch == true }) ?? false
        }

        public func setLight(_ on: Bool) async -> Bool {
            let result = try? await onQueue { [self] in
                guard let device = videoInput?.device, device.hasTorch, device.isTorchAvailable else { return false }
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.torchMode = on ? .on : .off
                return on
            }
            return result ?? false
        }

        public func soundLevel() -> Double { lock.withLock { level } }

        /// Speech is at about -30 dB and up; a quiet room is under -50.
        static func level(decibels: Float) -> Double { min(1, max(0, Double(decibels + 50) / 50)) }
    }
#endif
