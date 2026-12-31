import AUNCoreBridge
import AUNPlayer
import Observation

public enum LoadState<Value: Sendable>: Sendable {
    case loading
    case loaded(Value)
    case failed
}

@MainActor @Observable
public final class HomeViewModel {
    public private(set) var state: LoadState<[HomeRail]> = .loading
    private let catalog: any CatalogServicing
    static let railLimit = 12

    public init(catalog: any CatalogServicing) { self.catalog = catalog }

    public func load(language: AppLanguage = .en) async {
        do {
            let rails: [HomeRail]
            if let ranked = catalog as? any RankedHomeServing {
                rails = try await ranked.rankedHome(language: language, limit: Self.railLimit)
            } else {
                rails = try await catalog.homeRails(limit: Self.railLimit)
            }
            try Task.checkCancellation()
            state = .loaded(rails)
        } catch is CancellationError {
            return
        } catch {
            AUNLog.network.error("Home failed: \(error)")
            state = .failed
        }
    }
}

public struct WatchContent: Sendable {
    public var video: Video
    public var chapters: [Chapter]
    /// Other videos to watch next, as the web and Android watch pages list them; empty when they can't load.
    public var upNext: [Video] = []

    /// At most `limit` distinct videos from `rails`, in rail order, without the one being watched.
    static func upNext(from rails: [HomeRail], excluding id: String, limit: Int = 6) -> [Video] {
        var seen: Set<String> = [id]
        return Array(rails.flatMap(\.videos).filter { seen.insert($0.id).inserted }.prefix(limit))
    }
}

@MainActor @Observable
public final class WatchViewModel {
    public private(set) var state: LoadState<WatchContent> = .loading
    public let player: PlayerController
    let catalog: any CatalogServicing
    private let videoID: String

    public init(
        videoID: String, catalog: any CatalogServicing, positions: PlaybackPositionStore = PlaybackPositionStore()
    ) {
        self.videoID = videoID
        self.catalog = catalog
        player = PlayerController(
            subtitleLoader: { url in try await catalog.subtitleText(url: url) }, positions: positions)
    }

    /// Not played because its channel is blocked on this device: loaded again once it is not, whether or not a page has
    /// shown it as blocked in between (blocked and unblocked in other windows).
    public private(set) var isHeldBack = false

    /// Its channel was blocked: nothing plays.
    public func holdBack() {
        isHeldBack = true
        player.stop()
    }

    /// Loads the page and starts this video, or hands a Short to `openShort` and stays as it is. The next video never starts by itself (spec 21.6).
    public func load(
        language: AppLanguage, autoplay: Bool = true, includeRecommendations: Bool = true, resume: Bool = true,
        openShort: ((Video) -> Void)? = nil
    ) async {
        state = .loading
        isHeldBack = false
        do {
            let video = try await catalog.video(id: videoID)
            // The page was closed, or another video opened, before the answer.
            try Task.checkCancellation()
            // A link or a list that does not say so: a Short plays in the tall player, never here.
            if video.isShort, let openShort { return openShort(video) }
            // Subtitles and chapters are optional extras: the video should still play if they fail.
            async let tracks = try? catalog.subtitles(videoID: videoID)
            async let chapters = try? catalog.chapters(videoID: videoID)
            // Up next comes from the home rails; the page is complete without it.
            async let rails = includeRecommendations ? try? catalog.homeRails(limit: 12) : nil
            let (loadedTracks, loadedChapters, loadedRails) = await (tracks ?? [], chapters ?? [], rails ?? [])
            try Task.checkCancellation()
            state = .loaded(
                WatchContent(
                    video: video, chapters: loadedChapters,
                    upNext: WatchContent.upNext(from: loadedRails, excluding: videoID)))
            guard !ViewerBlockStore.shared.isChannelBlocked(id: video.channelID, name: video.channelName) else {
                return isHeldBack = true
            }
            guard video.isPlayable, let url = video.playURL else { return }
            player.load(
                PlaybackItem(
                    url: url, title: video.displayTitle(language), subtitle: video.creditLine(language),
                    isCredited: !video.collaborators.isEmpty,
                    resolutions: video.availableResolutions, subtitles: loadedTracks, chapters: loadedChapters,
                    resumeID: video.isLive || !resume ? nil : video.id),
                autoplay: autoplay)
        } catch is CancellationError {
            return
        } catch {
            AUNLog.network.error("Watch failed: \(error)")
            state = .failed
        }
    }

    /// What is being reported, while its page is open (Apple TV).
    public private(set) var reportRequest: ViewerReportRequest?
    private var playsAfterReport = false

    /// Opens the page that says where to report; the video does not go on behind it.
    public func report(_ request: ViewerReportRequest) {
        // Another page over an open one: paused by the first
        if reportRequest == nil { playsAfterReport = player.player.timeControlStatus != .paused }
        player.pause()
        reportRequest = request
    }

    /// The page is closed: the video goes on if it was playing.
    public func reportClosed() {
        guard reportRequest != nil else { return }
        reportRequest = nil
        if playsAfterReport { player.play() }
        playsAfterReport = false
    }
}

extension HomeRailKind {
    var titleKey: String { "rail.\(rawValue)" }
}
