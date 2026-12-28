import AUNCoreBridge
import Foundation
import Observation

/// The watch page's like, channel card, subscription and bell, and a channel page's header (without a video). Every
/// write is shown at once and put back if the server refuses it.
@MainActor @Observable
public final class WatchEngagementModel {
    public let videoID: String?
    public let channelID: String?
    public private(set) var like = VideoEngagement()
    public private(set) var channel: ChannelSummary?
    public private(set) var subscription: SubscriptionState?
    public private(set) var bell: BellLevel?
    public private(set) var isWorking = false
    @ObservationIgnored let actions: ViewerActions

    public init(videoID: String?, channelID: String?, actions: ViewerActions) {
        self.videoID = videoID
        let id = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.channelID = id?.isEmpty == false ? id : nil
        self.actions = actions
    }

    public var isSubscribed: Bool { subscription?.isSubscribed ?? false }

    /// The count of the subscription answer, which follows the viewer's own change, else the channel card's.
    public var subscriberCount: Int? { subscription?.subscriberCount ?? channel?.subscribersCount }

    @ObservationIgnored private var likeWrites = 0
    @ObservationIgnored private var subscriptionWrites = 0
    @ObservationIgnored private var likeReads = 0
    @ObservationIgnored private var hasLikeCount = false

    public func load() async {
        await loadLike()
        if let channelID, channel == nil {
            do {
                channel = try await actions.engagement.channel(id: channelID)
            } catch {
                await actions.failedRead(error, .subscribe)
            }
        }
        await loadSubscription()
    }

    private func loadLike() async {
        guard let videoID else { return }
        let started = likeWrites
        likeReads += 1
        defer { likeReads -= 1 }
        do {
            let loaded = try await actions.engagement.engagement(videoID: videoID)
            if likeWrites == started, started.isMultiple(of: 2) {
                like = loaded
                hasLikeCount = true
            } else if !hasLikeCount {
                // A write overtook the first read. Use its count and keep the viewer's newer choice.
                let delta = loaded.isLiked == like.isLiked ? 0 : (like.isLiked ? 1 : -1)
                like = VideoEngagement(isLiked: like.isLiked, likesCount: max(0, loaded.likesCount + delta))
                hasLikeCount = true
            }
        } catch {
            await actions.failedRead(error, .like)
        }
    }

    private func loadSubscription() async {
        let started = subscriptionWrites
        guard let channelID, actions.isSignedIn else {
            (subscription, bell) = (nil, nil)
            return
        }
        do {
            let loaded = try await actions.engagement.subscription(channelID: channelID)
            guard subscriptionWrites == started, started.isMultiple(of: 2) else { return }
            subscription = loaded
            bell = loaded.isSubscribed ? .highlights : nil
            if loaded.isSubscribed {
                let level = await loadBell(channelID: channelID)
                if subscriptionWrites == started { bell = level }
            }
        } catch {
            await actions.failedRead(error, .subscribe)
        }
    }

    private func loadBell(channelID: String) async -> BellLevel {
        do {
            return try await actions.engagement.bell(channelID: channelID) ?? .highlights
        } catch {
            await actions.failedRead(error, .bell)
            return .highlights
        }
    }

    public func toggleLike() async {
        guard let videoID, !isWorking, !actions.isHidden(.like) else { return }
        isWorking = true
        defer { isWorking = false }
        let wasGuest = !actions.isSignedIn
        let hadLikeState = hasLikeCount
        guard await actions.ensureSignedIn() else { return }
        if wasGuest {
            await load()
        } else if !hadLikeState, likeReads == 0 {
            await loadLike()
        }
        let liked = wasGuest || !hadLikeState || !like.isLiked
        guard actions.isSignedIn, !actions.isHidden(.like), like.isLiked != liked else { return }
        likeWrites += 1
        defer { likeWrites += 1 }
        let before = like
        let delta = liked ? 1 : -1
        like = VideoEngagement(isLiked: liked, likesCount: max(0, like.likesCount + delta))
        let hadCount = hasLikeCount
        do {
            try await actions.engagement.setLiked(liked, videoID: videoID)
        } catch {
            like =
                hadCount || !hasLikeCount
                ? before
                : VideoEngagement(isLiked: before.isLiked, likesCount: max(0, like.likesCount - delta))
            await actions.failed(error, .like)
        }
    }

    public func toggleSubscription() async {
        guard let channelID, !isWorking, !actions.isHidden(.subscribe) else { return }
        isWorking = true
        defer { isWorking = false }
        let wasGuest = !actions.isSignedIn
        let hadSubscriptionState = subscription != nil
        guard await actions.ensureSignedIn() else { return }
        if wasGuest {
            await load()
        } else if !hadSubscriptionState {
            await loadSubscription()
        }
        let subscribe = wasGuest || !hadSubscriptionState || !isSubscribed
        guard actions.isSignedIn, !actions.isHidden(.subscribe), subscribe != isSubscribed else { return }
        subscriptionWrites += 1
        defer { subscriptionWrites += 1 }
        let before = (subscription, bell)
        let count = subscriberCount ?? 0
        subscription = SubscriptionState(
            channelID: channelID, isSubscribed: subscribe, subscriberCount: max(0, count + (subscribe ? 1 : -1)))
        bell = subscribe ? .highlights : nil
        do {
            subscription = try await SubscriptionChanges.shared.changing(channelID, to: subscribe) {
                try await actions.engagement.setSubscribed(subscribe, channelID: channelID)
            }
            if subscribe { bell = await loadBell(channelID: channelID) }
        } catch {
            (subscription, bell) = before
            await actions.failed(error, .subscribe)
        }
    }

    public func setBell(_ level: BellLevel) async {
        guard let channelID, isSubscribed, level != bell, !isWorking, !actions.isHidden(.bell) else { return }
        isWorking = true
        subscriptionWrites += 1
        defer {
            subscriptionWrites += 1
            isWorking = false
        }
        let before = bell
        bell = level
        do {
            try await actions.engagement.setBell(level, channelID: channelID)
        } catch {
            bell = before
            await actions.failed(error, .bell)
        }
    }
}

/// The Save sheet: Watch later, the viewer's playlists with this video ticked, and a new playlist.
@MainActor @Observable
public final class SavePlaylistsModel {
    public enum Phase: Equatable, Sendable { case loading, loaded, failed }
    public let videoID: String
    public private(set) var phase = Phase.loading
    public private(set) var inWatchLater = false
    public private(set) var playlists: [ViewerPlaylist] = []
    public private(set) var isCreating = false
    public private(set) var isUpdatingWatchLater = false
    private var updatingPlaylists: Set<String> = []

    public func isUpdating(_ playlist: ViewerPlaylist) -> Bool { updatingPlaylists.contains(playlist.id) }
    @ObservationIgnored let actions: ViewerActions

    public init(videoID: String, actions: ViewerActions) {
        self.videoID = videoID
        self.actions = actions
    }

    public func contains(_ playlist: ViewerPlaylist) -> Bool { playlist.videoIDs.contains(videoID) }

    public func load() async {
        do {
            inWatchLater = try await actions.library.isInWatchLater(videoID: videoID)
            var all: [ViewerPlaylist] = []
            var cursor: String?
            for _ in 0..<10 {
                let page = try await actions.library.playlists(cursor: cursor)
                all += page.items
                cursor = page.next
                if cursor == nil { break }
            }
            playlists = all
            phase = .loaded
        } catch CoreError.cancelled {
            return
        } catch {
            phase = .failed
            await actions.failed(error, .save)
        }
    }

    public func toggleWatchLater() async {
        guard !isUpdatingWatchLater else { return }
        isUpdatingWatchLater = true
        defer { isUpdatingWatchLater = false }
        let saved = !inWatchLater
        inWatchLater = saved
        do {
            try await actions.library.setWatchLater(saved, videoID: videoID)
        } catch {
            inWatchLater = !saved
            await actions.failed(error, .save)
        }
    }

    public func toggle(_ playlist: ViewerPlaylist) async {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }),
            updatingPlaylists.insert(playlist.id).inserted
        else { return }
        defer { updatingPlaylists.remove(playlist.id) }
        let adding = !contains(playlists[index])
        edit(playlist.id, adding: adding)
        do {
            if adding {
                try await actions.library.add(videoID: videoID, toPlaylist: playlist.id)
            } else {
                try await actions.library.remove(videoID: videoID, fromPlaylist: playlist.id)
            }
        } catch CoreError.conflict where adding {
            // Already there (saved from another device meanwhile): what is shown is right.
        } catch {
            edit(playlist.id, adding: !adding)
            await actions.failed(error, .save)
        }
    }

    private func edit(_ id: String, adding: Bool) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].videoIDs.removeAll { $0 == videoID }
        if adding { playlists[index].videoIDs.append(videoID) }
    }

    /// Makes the playlist and saves the video to it. False when the title is empty or the server refused.
    public func create(title: String, visibility: PlaylistVisibility) async -> Bool {
        guard !isCreating, !ViewerText.trimmed(title).isEmpty else { return false }
        isCreating = true
        defer { isCreating = false }
        do {
            var playlist = try await actions.library.createPlaylist(title: title, visibility: visibility)
            updatingPlaylists.insert(playlist.id)
            defer { updatingPlaylists.remove(playlist.id) }
            playlists.insert(playlist, at: 0)
            do {
                try await actions.library.add(videoID: videoID, toPlaylist: playlist.id)
            } catch CoreError.conflict {
                // The video is already in the playlist.
            }
            playlist.videoIDs = [videoID]
            if let index = playlists.firstIndex(where: { $0.id == playlist.id }) { playlists[index] = playlist }
            return true
        } catch {
            await actions.failed(error, .save)
            return false
        }
    }
}

/// The in-app report of a video, a channel or (from the stacked comments and chat PR) other content.
@MainActor @Observable
public final class ReportModel {
    public enum Phase: Equatable, Sendable { case editing, sending, sent, alreadyReported }
    public let target: ReportTarget
    public let id: String
    public var reason: ReportReason?
    public var details = ""
    public private(set) var phase = Phase.editing
    @ObservationIgnored let actions: ViewerActions

    public init(target: ReportTarget, id: String, actions: ViewerActions) {
        self.target = target
        self.id = id
        self.actions = actions
    }

    public var canSend: Bool {
        reason != nil && phase == .editing && ViewerText.length(details) <= ViewerText.reportLimit
    }

    public func send() async {
        guard let reason, canSend else { return }
        phase = .sending
        do {
            try await actions.engagement.report(target, id: id, reason: reason, details: details)
            phase = .sent
        } catch CoreError.refused(let refusal) where refusal.code == Refusal.alreadyReported {
            phase = .alreadyReported
        } catch {
            phase = .editing
            await actions.failed(error, .report)
        }
    }
}

/// When a signed-in viewer's watch is saved to history, as the web does: when playback starts, after every 30 seconds
/// of playback, and when the page closes. Seeks are not playback.
public struct HistoryCadence: Equatable, Sendable {
    public static let interval: Double = 30
    private var started = false
    private var played: Double = 0
    private var lastTime: Double?
    /// Five-second samples at 2× can advance ten seconds, plus scheduling jitter.
    private static let maxPlaybackStep: Double = 12

    public init() {}

    /// Called every few seconds with the player's time; true when this tick should be saved.
    public mutating func tick(time: Double, isPlaying: Bool) -> Bool {
        defer { lastTime = time }
        guard isPlaying else { return false }
        if let lastTime, time > lastTime, time - lastTime <= Self.maxPlaybackStep { played += time - lastTime }
        if !started {
            started = true
            played = 0
            return true
        }
        guard played >= Self.interval else { return false }
        played -= Self.interval
        return true
    }

    /// The page closes: save the last position if anything was watched.
    public func leaves() -> Bool { started }
}
