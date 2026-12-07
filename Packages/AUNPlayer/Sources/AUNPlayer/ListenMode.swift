import AUNCoreBridge
import AVFoundation
import Foundation
import Observation

/// Sleep timer presets for Listen mode (Epic 14).
public enum SleepTimerPreset: Hashable, Sendable {
    case off
    case minutes(Int)
    case endOfEpisode

    public static let standard: [SleepTimerPreset] = [
        .off,
        .minutes(15),
        .minutes(30),
        .minutes(45),
        .minutes(60),
        .endOfEpisode,
    ]
}

public struct SleepTimerState: Hashable, Sendable {
    public var preset: SleepTimerPreset = .off
    public var expiresAt: Date?

    public var isActive: Bool { preset != .off }

    public func remainingSeconds(at now: Date) -> TimeInterval? {
        guard case .minutes = preset, let expiresAt else { return nil }
        return max(0, expiresAt.timeIntervalSince(now))
    }

    public func isExpired(at now: Date) -> Bool {
        guard case .minutes = preset, let expiresAt else { return false }
        return now >= expiresAt
    }

    public init(preset: SleepTimerPreset = .off, expiresAt: Date? = nil) {
        self.preset = preset
        self.expiresAt = expiresAt
    }
}

public struct QueueEntry: Identifiable, Hashable, Sendable {
    public var id: String { videoId }
    public var videoId: String
    public var playbackItem: PlaybackItem
    public var audioURL: URL?
    public var durationSeconds: Double?

    public init(videoId: String, playbackItem: PlaybackItem, audioURL: URL? = nil, durationSeconds: Double? = nil) {
        self.videoId = videoId
        self.playbackItem = playbackItem
        self.audioURL = audioURL
        self.durationSeconds = durationSeconds
    }
}

/// Manages Listen mode (audio-only playback), sleep timer, and up-next queue across iOS, macOS, and tvOS.
/// Gated by `listenMode` from `GET /api/me/features`, authenticated session (E14-D3), and non-Kids Mode (E20).
@MainActor @Observable
public final class ListenModeManager {
    public private(set) var listenModeEnabled: Bool
    public private(set) var isSignedIn: Bool
    public private(set) var isKidsMode: Bool
    public private(set) var isAudioOnly: Bool = false
    public private(set) var sleepTimer = SleepTimerState()
    public private(set) var queue: [QueueEntry] = []
    public private(set) var currentIndex: Int = -1

    /// True only when the server feature switch is on, the viewer is signed in (E14-D3), and Kids Mode is off.
    public var canUseListenMode: Bool { listenModeEnabled && isSignedIn && !isKidsMode }

    public var currentEntry: QueueEntry? {
        queue.indices.contains(currentIndex) ? queue[currentIndex] : nil
    }

    public var upNext: [QueueEntry] {
        guard queue.indices.contains(currentIndex) else { return queue }
        return Array(queue.dropFirst(currentIndex + 1))
    }

    private let now: @Sendable () -> Date
    @ObservationIgnored private weak var attachedController: PlayerController?
    @ObservationIgnored private var sleepTimerTask: Task<Void, Never>?

    public init(
        listenModeEnabled: Bool = false,
        isSignedIn: Bool = false,
        isKidsMode: Bool = false,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.listenModeEnabled = listenModeEnabled
        self.isSignedIn = isSignedIn
        self.isKidsMode = isKidsMode
        self.now = now
    }

    deinit {
        sleepTimerTask?.cancel()
    }

    /// Attaches a `PlayerController` so turning off the switch reverts audio-only playback,
    /// timed sleep timers fire in the foreground or background, and end-of-episode pauses automatically.
    public func attach(controller: PlayerController?) {
        attachedController = controller
        controller?.onItemEnded = { [weak self, weak controller] in
            self?.handleEpisodeEnded(controller: controller)
        }
    }

    /// Updates feature switch, sign-in state (E14-D3), and Kids Mode gate together.
    /// If Listen mode becomes unavailable while active, reverts the player back to video cleanly.
    public func applyContext(
        features: UserFeatures,
        isSignedIn: Bool,
        isKidsMode: Bool = false,
        controller: PlayerController? = nil
    ) {
        self.isSignedIn = isSignedIn
        self.isKidsMode = isKidsMode
        setFeatureEnabled(features.isOn(.listenMode), controller: controller)
    }

    public func setFeatureEnabled(_ enabled: Bool, controller: PlayerController? = nil) {
        let shouldDisable = !(enabled && isSignedIn && !isKidsMode)
        if shouldDisable {
            if isAudioOnly {
                setAudioOnly(false, controller: controller ?? attachedController)
            }
            cancelSleepTimer()
        }
        listenModeEnabled = enabled
    }

    /// Updates Kids Mode state (E20); enabling Kids Mode immediately reverts active audio-only playback.
    public func setKidsMode(_ enabled: Bool, controller: PlayerController? = nil) {
        isKidsMode = enabled
        if enabled {
            if isAudioOnly {
                setAudioOnly(false, controller: controller ?? attachedController)
            }
            cancelSleepTimer()
        }
    }

    /// Wires `listenMode` from `GET /api/me/features` (keeps existing sign-in & Kids Mode state).
    public func applyFeatures(_ features: UserFeatures, controller: PlayerController? = nil) {
        setFeatureEnabled(features.isOn(.listenMode), controller: controller)
    }

    /// Switches between Video and Listen (audio-only) modes, preserving position, speed, subtitle, and quality.
    /// Works for both multi-audio demuxed HLS (`audioURL`) and single-track streams (deselects video tracks & caps bitrate).
    public func setAudioOnly(_ enabled: Bool, controller: PlayerController? = nil) {
        if enabled && !canUseListenMode { return }
        guard isAudioOnly != enabled else { return }
        isAudioOnly = enabled

        let targetController = controller ?? attachedController
        guard let targetController else { return }

        // Apply audio-only track deselection, bitrate cap, and `.spokenAudio` session mode BEFORE any reload
        // so `PlayerController.configureAudioSession()` preserves `.spokenAudio` during `load(...)`.
        targetController.setAudioOnly(enabled)

        // If an audio-only rendition URL is available, swap streams cleanly while preserving subtitle & quality choices.
        if let entry = currentEntry, let audioURL = entry.audioURL {
            let resumeTime = targetController.currentTime
            let wasPlaying = targetController.isPlaying
            let savedSpeed = targetController.speed
            let savedQuality = targetController.quality
            let savedSubtitleID = targetController.selectedSubtitleID

            var target = entry.playbackItem
            target.url = enabled ? audioURL : entry.playbackItem.url
            targetController.load(target, autoplay: false)
            targetController.setQuality(savedQuality)
            if let savedSubtitleID { targetController.selectSubtitle(id: savedSubtitleID) }
            targetController.setSpeed(savedSpeed)
            if resumeTime > 0 { targetController.seek(to: resumeTime) }
            if wasPlaying { targetController.play() }
        }
    }

    public func setSleepTimer(_ preset: SleepTimerPreset, scheduleClock: Bool = true) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        switch preset {
        case .off:
            sleepTimer = SleepTimerState(preset: .off, expiresAt: nil)
        case .endOfEpisode:
            sleepTimer = SleepTimerState(preset: .endOfEpisode, expiresAt: nil)
        case .minutes(let mins):
            let clamped = max(1, mins)
            let deadline = now().addingTimeInterval(Double(clamped) * 60)
            sleepTimer = SleepTimerState(preset: .minutes(clamped), expiresAt: deadline)
            if scheduleClock {
                scheduleSleepDeadline(deadline)
            }
        }
    }

    public func cancelSleepTimer() { setSleepTimer(.off, scheduleClock: false) }

    /// Evaluates timed sleep timer; pauses `controller` and returns true when expired.
    @discardableResult
    public func tickSleepTimer(controller: PlayerController? = nil) -> Bool {
        guard sleepTimer.isExpired(at: now()) else { return false }
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimer = SleepTimerState()
        (controller ?? attachedController)?.pause()
        return true
    }

    /// Evaluates end-of-episode sleep timer when an item finishes; returns true if playback was paused.
    @discardableResult
    public func handleEpisodeEnded(controller: PlayerController? = nil) -> Bool {
        guard sleepTimer.preset == .endOfEpisode else { return false }
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimer = SleepTimerState()
        (controller ?? attachedController)?.pause()
        return true
    }

    private func scheduleSleepDeadline(_ deadline: Date) {
        sleepTimerTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let remaining = deadline.timeIntervalSince(self.now())
                if remaining <= 0 {
                    self.tickSleepTimer(controller: self.attachedController)
                    return
                }
                let step = min(remaining, 15.0)
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, step) * 1_000_000_000))
            }
        }
    }

    public func setNowPlaying(_ entry: QueueEntry) {
        if let idx = queue.firstIndex(where: { $0.videoId == entry.videoId }) {
            queue[idx] = entry
            currentIndex = idx
        } else {
            queue.insert(entry, at: 0)
            currentIndex = 0
        }
    }

    public func playNext(_ entry: QueueEntry) {
        queue.removeAll { $0.videoId == entry.videoId }
        let insertAt = currentIndex >= 0 ? min(currentIndex + 1, queue.count) : 0
        queue.insert(entry, at: insertAt)
    }

    public func addToEnd(_ entry: QueueEntry) {
        guard !queue.contains(where: { $0.videoId == entry.videoId }) else { return }
        queue.append(entry)
    }

    public func removeFromQueue(videoId: String) {
        guard let idx = queue.firstIndex(where: { $0.videoId == videoId }) else { return }
        queue.remove(at: idx)
        if queue.isEmpty {
            currentIndex = -1
        } else if idx < currentIndex {
            currentIndex -= 1
        } else if idx == currentIndex {
            currentIndex = min(currentIndex, queue.count - 1)
        }
    }

    public func moveQueueItem(from source: Int, to destination: Int) {
        guard queue.indices.contains(source), queue.indices.contains(destination), source != destination else { return }
        let activeId = currentEntry?.videoId
        let item = queue.remove(at: source)
        queue.insert(item, at: destination)
        if let activeId, let newIdx = queue.firstIndex(where: { $0.videoId == activeId }) {
            currentIndex = newIdx
        }
    }

    @discardableResult
    public func advance() -> QueueEntry? {
        let next = currentIndex + 1
        guard queue.indices.contains(next) else { return nil }
        currentIndex = next
        return queue[next]
    }

    public func clearUpNext() {
        if let current = currentEntry {
            queue = [current]
            currentIndex = 0
        } else {
            queue = []
            currentIndex = -1
        }
    }
}
