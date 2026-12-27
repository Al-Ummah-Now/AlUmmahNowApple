import AUNCoreBridge
import Foundation
import Observation

/// A channel's page: its card with Subscribe and the bell, its videos, and its community posts with their likes and
/// poll votes.
@MainActor @Observable
public final class ChannelPageModel {
    public enum Tab: String, CaseIterable, Hashable, Sendable { case videos, posts }
    public enum Phase: Equatable, Sendable { case loading, loaded, failed }

    public let channelID: String
    public let header: WatchEngagementModel
    public var tab = Tab.videos
    public private(set) var videos: [Video] = []
    public private(set) var videosNext: String?
    public private(set) var videosPhase = Phase.loading
    public private(set) var posts: [CommunityPost] = []
    public private(set) var postsPage = 1
    public private(set) var postsHasMore = false
    public private(set) var postsPhase = Phase.loading
    /// The post whose poll vote is on its way.
    public private(set) var voting: String?
    @ObservationIgnored let actions: ViewerActions
    /// Only this post, on a page of its own.
    @ObservationIgnored private let postID: String?

    public init(channelID: String, actions: ViewerActions, tab: Tab = .videos, postID: String? = nil) {
        self.postID = postID
        self.channelID = channelID
        self.actions = actions
        self.tab = tab
        header = WatchEngagementModel(videoID: nil, channelID: channelID, actions: actions)
    }

    public func load() async {
        await header.load()
        switch tab {
        case .videos: await loadVideos()
        case .posts: await loadPosts()
        }
    }

    public func loadVideos() async {
        if videos.isEmpty { videosPhase = .loading }
        do {
            let page = try await actions.community.channelVideos(channelID: channelID, cursor: nil)
            videos = page.items
            videosNext = page.next
            videosPhase = .loaded
        } catch {
            videosPhase = videos.isEmpty ? .failed : .loaded
        }
    }

    public func loadMoreVideos() async {
        guard let cursor = videosNext else { return }
        if let page = try? await actions.community.channelVideos(channelID: channelID, cursor: cursor) {
            let known = Set(videos.map(\.id))
            videos += page.items.filter { !known.contains($0.id) }
            videosNext = page.next
        }
    }

    public func loadPosts() async {
        if posts.isEmpty { postsPhase = .loading }
        do {
            let page =
                if let postID {
                    ViewerPage(items: [try await actions.community.post(channelID: channelID, id: postID)])
                } else {
                    try await actions.community.posts(channelID: channelID, page: 1)
                }
            posts = page.items
            postsPage = 1
            postsHasMore = page.next != nil
            postsPhase = .loaded
        } catch CoreError.featureOff {
            posts = []
            postsPhase = .loaded
            await actions.failed(CoreError.featureOff, .community)
        } catch CoreError.notFound where postID != nil {
            // Its one post was deleted, or is not for this viewer any more.
            posts = []
            postsPhase = .loaded
        } catch {
            postsPhase = posts.isEmpty ? .failed : .loaded
        }
    }

    public func loadMorePosts() async {
        guard postsHasMore else { return }
        if let page = try? await actions.community.posts(channelID: channelID, page: postsPage + 1) {
            let known = Set(posts.map(\.id))
            posts += page.items.filter { !known.contains($0.id) }
            postsPage += 1
            postsHasMore = page.next != nil
        }
    }

    public func toggleLike(_ post: CommunityPost) async {
        guard await actions.ensureSignedIn() else { return }
        let liked = !post.viewerHasLiked
        update(post.id) {
            $0.viewerHasLiked = liked
            $0.likes = max(0, $0.likes + (liked ? 1 : -1))
        }
        do {
            let result = try await actions.community.setLiked(liked, post: post)
            update(post.id) {
                $0.viewerHasLiked = result.isLiked
                $0.likes = result.likesCount
            }
        } catch {
            update(post.id) {
                $0.viewerHasLiked = post.viewerHasLiked
                $0.likes = post.likes
            }
            await actions.failed(error, .community)
        }
    }

    /// Votes once; the results replace the options.
    public func vote(_ post: CommunityPost, options: [String]) async {
        guard voting == nil, !options.isEmpty, post.viewerPollVote.isEmpty, await actions.ensureSignedIn() else {
            return
        }
        voting = post.id
        defer { voting = nil }
        do {
            let poll = try await actions.community.vote(options, post: post)
            update(post.id) {
                $0.poll = poll
                $0.viewerPollVote = options
            }
        } catch {
            await actions.failed(error, .community)
        }
    }

    /// A post comment written or removed changes the post's count.
    public func commentsChanged(_ post: CommunityPost, count: Int) {
        update(post.id) { $0.comments = count }
    }

    private func update(_ id: String, _ change: (inout CommunityPost) -> Void) {
        if let index = posts.firstIndex(where: { $0.id == id }) { change(&posts[index]) }
    }
}
