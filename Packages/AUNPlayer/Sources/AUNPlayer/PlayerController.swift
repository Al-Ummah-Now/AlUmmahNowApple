import AUNCoreBridge
import AVFoundation
import Combine
import CoreMedia
import Observation

public struct PlaybackItem: Hashable, Sendable {
    /// Set when the video's position is kept for coming back to it; never for live.
    public var resumeID: String?
    public var url: URL
    /// Other copies of the same video, in the order to try them when one does not play.
    public var others: [URL]
    public var title: String
    public var subtitle: String?
    /// The subtitle names several channels: the Apple TV player shows it with the title over its bar.
    public var isCredited: Bool
    public var resolutions: [String]
    public var subtitles: [SubtitleTrack]
    public var chapters: [Chapter]
    /// Where it starts, when that is neither the beginning nor the kept position (a premiere's moment).
    public var startAt: Double?

    public init(
        url: URL, title: String, subtitle: String? = nil, isCredited: Bool = false, resolutions: [String] = [],
        subtitles: [SubtitleTrack] = [], chapters: [Chapter] = [], resumeID: String? = nil, startAt: Double? = nil,
        others: [URL] = []
    ) {
        self.others = others
        self.startAt = startAt
        self.resumeID = resumeID
        self.url = url
        self.title = title
        self.subtitle = subtitle
        self.isCredited = isCredited
        self.resolutions = resolutions
        self.subtitles = subtitles
        self.chapters = chapters
    }
}

public enum PlayerQuality: Hashable, Sendable {
    case auto
    case maximum(height: Int)

    /// Highest first, with Auto at the top. Ignores labels that aren't of the form "720p".
    public static func options(from resolutions: [String]) -> [PlayerQuality] {
        let heights = Set(resolutions.compactMap { Int($0.lowercased().replacingOccurrences(of: "p", with: "")) })
        return [.auto] + heights.sorted(by: >).map { .maximum(height: $0) }
    }

    var preferredMaximumResolution: CGSize {
        switch self {
        case .auto: .zero
        case .maximum(let height): CGSize(width: (Double(height) * 16 / 9).rounded(.up), height: Double(height))
        }
    }
}

public enum PlayerPhase: Hashable, Sendable {
    case idle, loading, ready, failed
}

/// Platform-neutral control over one AVPlayer. Surfaces render it; features only talk to this.
@MainActor @Observable
public final class PlayerController {
    public nonisolated static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    public nonisolated static let skipInterval: Double = 10

    public let player: AVPlayer
    public private(set) var item: PlaybackItem?
    public private(set) var phase: PlayerPhase = .idle
    public private(set) var isPlaying = false
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var quality: PlayerQuality = .auto
    public private(set) var speed: Float = 1
    public private(set) var isAudioOnly = false
    /// A seek is on its way: the player still reports where it was.
    public private(set) var isSeeking = false
    @ObservationIgnored private(set) var seekCount = 0
    public private(set) var selectedSubtitleID: String?
    public private(set) var currentCue: SubtitleCue?
    /// Invoked on the main actor when the current player item finishes playing.
    @ObservationIgnored public var onItemEnded: (@MainActor () -> Void)?

    public var qualityOptions: [PlayerQuality] { PlayerQuality.options(from: item?.resolutions ?? []) }
    /// The choice of a font with vowel marks is offered with Arabic subtitles only.
    var hasArabicSubtitles: Bool {
        item?.subtitles.contains { CaptionVowelMarks.isArabic(language: $0.language) } ?? false
    }
    public var currentChapter: Chapter? { item?.chapters.last { $0.startTime <= currentTime } }

    private let subtitleLoader: @Sendable (URL) async throws -> String
    @ObservationIgnored private var cueTimeline = CueTimeline([])
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    #if os(iOS) || os(macOS)
        @ObservationIgnored private lazy var nowPlaying = NowPlayingCoordinator(controller: self)
    #endif

    /// Private media (the Admin app's review videos): no Now Playing info, no AirPlay or external playback and no
    /// picture in picture, so nothing about the item leaves this window.
    public let isPrivateMedia: Bool
    /// The system's full-screen player stands over the page (iPhone and iPad).
    public internal(set) var isFullScreen = false

    /// Seconds between two saves of the position while playing.
    nonisolated static let saveInterval: Double = 5
    private let positions: PlaybackPositionStore?
    @ObservationIgnored private var savedTime: Double = 0
    /// Playing was asked for, whether or not the item can play.
    @ObservationIgnored private var isAskedToPlay = false
    /// Set while the app reads the item's bytes itself.
    @ObservationIgnored private var partLoader: MediaPartLoader?
    /// True until the seek to the kept position lands, so an early tick at 0 never replaces it.
    @ObservationIgnored private(set) var isResuming = false

    public convenience init(
        subtitleLoader: @escaping @Sendable (URL) async throws -> String, privateMedia: Bool = false,
        positions: PlaybackPositionStore? = nil
    ) {
        self.init(subtitleLoader: subtitleLoader, privateMedia: privateMedia, positions: positions, player: AVPlayer())
    }

    init(
        subtitleLoader: @escaping @Sendable (URL) async throws -> String, privateMedia: Bool = false,
        positions: PlaybackPositionStore?, player: AVPlayer
    ) {
        self.player = player
        self.subtitleLoader = subtitleLoader
        self.positions = privateMedia ? nil : positions
        isPrivateMedia = privateMedia
        if privateMedia {
            player.allowsExternalPlayback = false
            #if os(iOS)
                player.usesExternalPlaybackWhileExternalScreenIsActive = false
            #endif
        }
    }

    /// With a `reader` the item's address is only a name: its bytes come from the reader, part by part.
    public func load(_ newItem: PlaybackItem, autoplay: Bool = true, reader: MediaReader? = nil) {
        savePosition()
        teardownObservers()
        partLoader?.cancel()
        partLoader = reader.map(MediaPartLoader.init)
        isSeeking = false
        item = newItem
        phase = .loading
        quality = .auto
        selectedSubtitleID = nil
        currentCue = nil
        cueTimeline = CueTimeline([])
        currentTime = newItem.startAt ?? newItem.resumeID.flatMap { positions?.position(of: $0) } ?? 0
        savedTime = currentTime
        duration = 0

        let playerItem = AVPlayerItem(asset: partLoader?.asset(newItem.url) ?? AVURLAsset(url: newItem.url))
        playerItem.audioTimePitchAlgorithm = .timeDomain
        applyAudioOnlyPolicy(to: playerItem)
        #if os(tvOS)
            if newItem.isCredited { playerItem.externalMetadata = Self.titleView(newItem) }
        #endif
        player.defaultRate = speed
        isResuming = currentTime > 0
        if isResuming {
            // Exact, so a stream with few keyframes doesn't come back to the one before (which may be the start)
            let target = CMTime(seconds: currentTime, preferredTimescale: 600)
            playerItem.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) {
                [weak self, weak playerItem] _ in
                Task { @MainActor in
                    guard let self, let playerItem, self.player.currentItem === playerItem else { return }
                    self.isResuming = false
                }
            }
        }
        isAskedToPlay = autoplay
        player.replaceCurrentItem(with: playerItem)
        observe(playerItem)
        configureAudioSession()
        #if os(iOS) || os(macOS)
            if !isPrivateMedia { nowPlaying.activate() }
        #endif
        if autoplay { play() }
    }

    public func play() {
        isAskedToPlay = true
        player.playImmediately(atRate: speed)
    }

    public func pause() {
        isAskedToPlay = false
        player.pause()
    }

    public func togglePlayback() {
        if isPlaying { pause() } else { play() }
    }

    public func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(0, seconds), upper)
        isResuming = false
        isSeeking = false
        applyTime(target)
        seekCount += 1
        let seek = seekCount
        isSeeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) {
            [weak self] _ in
            Task { @MainActor in self?.finishSeek(seek) }
        }
    }

    /// A seek landed, or was given up for a newer one (whose own end counts).
    func finishSeek(_ seek: Int) {
        if seek == seekCount { isSeeking = false }
    }

    #if os(tvOS)
        /// The title over the player's own bar, with the channels under it.
        private static func titleView(_ item: PlaybackItem) -> [AVMetadataItem] {
            [(AVMetadataIdentifier.commonIdentifierTitle, item.title), (.iTunesMetadataTrackSubTitle, item.subtitle ?? "")]
                .map { identifier, text in
                    let line = AVMutableMetadataItem()
                    line.identifier = identifier
                    line.value = text as NSString
                    line.extendedLanguageTag = "und"
                    return line
                }
        }
    #endif

    /// Nothing is missing to go on playing; false while it loads.
    public var canKeepUp: Bool { player.currentItem?.isPlaybackLikelyToKeepUp ?? false }

    /// How far the newest moment of a live stream is ahead, nil for a video.
    public var secondsBehindLive: Double? {
        guard let item = player.currentItem, item.duration.isIndefinite, let range = item.seekableTimeRanges.last?.timeRangeValue
        else { return nil }
        return max(0, (range.start + range.duration).seconds - item.currentTime().seconds)
    }

    public func returnToLive() {
        guard let range = player.currentItem?.seekableTimeRanges.last?.timeRangeValue else { return }
        player.seek(to: range.start + range.duration)
        play()
    }

    public func skip(by delta: Double) { seek(to: currentTime + delta) }

    public func setQuality(_ newQuality: PlayerQuality) {
        quality = newQuality
        if !isAudioOnly {
            player.currentItem?.preferredMaximumResolution = newQuality.preferredMaximumResolution
        }
    }

    /// Toggles audio-first Listen mode on the active player item (E14-D5):
    /// deselects video tracks, caps bitrate on single-track streams, and uses `.spokenAudio` mode.
    public func setAudioOnly(_ enabled: Bool) {
        isAudioOnly = enabled
        if let currentItem = player.currentItem {
            applyAudioOnlyPolicy(to: currentItem)
        }
        configureAudioSession()
    }

    public func setSpeed(_ newSpeed: Float) {
        speed = newSpeed
        player.defaultRate = newSpeed
        if isPlaying { player.rate = newSpeed }
    }

    public func selectSubtitle(id: String?) {
        subtitleTask?.cancel()
        selectedSubtitleID = id
        cueTimeline = CueTimeline([])
        currentCue = nil
        guard let id, let track = item?.subtitles.first(where: { $0.id == id }) else { return }
        let loader = subtitleLoader
        subtitleTask = Task { [weak self] in
            do {
                let text = try await loader(track.url)
                guard !Task.isCancelled, let self, self.selectedSubtitleID == id else { return }
                self.cueTimeline = CueTimeline(WebVTT.markVowelRuns(WebVTT.parse(text), language: track.language))
                self.currentCue = self.cueTimeline.cue(at: self.currentTime)
            } catch {
                AUNLog.player.error("Subtitle load failed: \(error)")
            }
        }
    }

    /// Stops playback and releases observers. Call when the watch screen goes away.
    public func stop() {
        savePosition()
        player.pause()
        player.replaceCurrentItem(with: nil)
        teardownObservers()
        partLoader?.cancel()
        partLoader = nil
        phase = .idle
        item = nil
        isPlaying = false
        #if os(iOS) || os(macOS)
            if !isPrivateMedia { nowPlaying.deactivate() }
        #endif
    }

    private func observe(_ playerItem: AVPlayerItem) {
        playerItem.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated { self?.handle(status: status, error: playerItem.error) }
            }
            .store(in: &cancellables)
        playerItem.publisher(for: \.duration)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                MainActor.assumeIsolated {
                    if value.isNumeric { self?.duration = value.seconds }
                }
            }
            .store(in: &cancellables)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated { self?.handle(timeControl: status) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: playerItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.onItemEnded?() }
            }
            .store(in: &cancellables)
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.applyTime(time.seconds) }
        }
    }

    /// Goes on with the next copy from the same moment; false when there is none left.
    private func loadNextCopy() -> Bool {
        guard var next = item, !next.others.isEmpty else { return false }
        next.url = next.others.removeFirst()
        next.startAt = currentTime
        load(next, autoplay: isAskedToPlay)
        return true
    }

    private func handle(status: AVPlayerItem.Status, error: Error?) {
        switch status {
        case .readyToPlay:
            phase = .ready
            if let currentItem = player.currentItem {
                applyAudioOnlyPolicy(to: currentItem)
            }
        case .failed:
            AUNLog.player.error("Playback failed: \(String(describing: error))")
            if !loadNextCopy() { phase = .failed }
        default:
            break
        }
    }

    #if os(macOS)
        /// The last one that started, in whichever window it is.
        private static weak var lastStarted: PlayerController?

        /// One video is heard at a time: the one that starts pauses the one before.
        private func pauseTheOther() {
            guard !isPrivateMedia, Self.lastStarted !== self else { return }
            Self.lastStarted?.pause()
            Self.lastStarted = self
        }
    #endif

    private func handle(timeControl status: AVPlayer.TimeControlStatus) {
        #if os(macOS)
            // The news can be older than a pause.
            if !isPlaying, status != .paused, player.timeControlStatus != .paused { pauseTheOther() }
        #endif
        isPlaying = status != .paused
        if !isPlaying { savePosition() }
        #if os(iOS) || os(macOS)
            if !isPrivateMedia { nowPlaying.update() }
        #endif
    }

    func applyTime(_ time: Double) {
        guard time.isFinite, !isResuming, !isSeeking else { return }
        currentTime = time
        let cue = cueTimeline.cue(at: time)
        if cue != currentCue { currentCue = cue }
        if abs(time - savedTime) >= Self.saveInterval { savePosition() }
    }

    /// The system can end the app with no warning, so this runs while playing, not only on the way out.
    private func savePosition() {
        guard phase == .ready, let id = item?.resumeID else { return }
        savedTime = currentTime
        positions?.save(currentTime, duration: duration, of: id)
    }

    private func teardownObservers() {
        cancellables.removeAll()
        subtitleTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func applyAudioOnlyPolicy(to playerItem: AVPlayerItem) {
        if isAudioOnly {
            playerItem.preferredPeakBitRate = 128_000
            playerItem.preferredMaximumResolution = CGSize(width: 1, height: 1)
        } else {
            playerItem.preferredPeakBitRate = 0
            playerItem.preferredMaximumResolution = quality.preferredMaximumResolution
        }
        for track in playerItem.tracks where track.assetTrack?.mediaType == .video {
            track.isEnabled = !isAudioOnly
        }
    }

    private func configureAudioSession() {
        #if os(iOS) || os(tvOS)
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: isAudioOnly ? .spokenAudio : .moviePlayback)
                try session.setActive(true)
            } catch {
                AUNLog.player.error("Audio session failed: \(error)")
            }
        #endif
    }
}
