import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A community post in a section of a channel's Home: its picture, the start of its text, and its counts.
struct SectionPostCard: View {
    @Environment(\.l10n) private var l10n
    let post: ViewerSectionPost

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            if let picture = post.picture { ThumbnailImage(url: picture) }
            if !post.text.isEmpty {
                Text(post.text).liveFont(.body).foregroundStyle(Fanous.textPrimary).lineLimit(4)
                    .multilineTextAlignment(.leading)
            }
            if post.videoId != nil {
                Label(l10n("viewer.post.watchVideo"), systemImage: "play.rectangle").liveFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            if post.pinned == true {
                Label(l10n("viewer.comments.pinned"), systemImage: "pin").liveFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            Text(DisplayFormat.meta([post.date(l10n), comments], l10n.language)).liveFont(.caption)
                .foregroundStyle(Fanous.textSecondary)
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        #if !os(tvOS)
            .fanousMaterial(.card) { .rounded($0.lg) }
        #endif
    }

    private var comments: String? {
        guard let count = post.comments, count > 0 else { return nil }
        return DisplayFormat.comments(count, l10n)
    }
}

extension ViewerSectionPost {
    fileprivate func date(_ l10n: L10n) -> String? {
        createdAt?.value.map { DisplayFormat.published($0, to: Date(), l10n.language) }
    }
}

/// One community post on a page of its own, with its comments. `post` is what the page it was opened from shows of it.
struct ChannelPostPage: View {
    @Environment(\.l10n) private var l10n
    let postID: String
    let channelID: String
    var post: ViewerSectionPost?
    let openVideo: (String) -> Void
    #if os(iOS) || os(macOS)
        @Environment(ViewerActions.self) private var actions: ViewerActions?
    #endif

    #if os(tvOS)
        private static let width: CGFloat = 1400
    #else
        private static let width: CGFloat = 760
    #endif

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content { withAnimation { proxy.scrollTo(Self.comments, anchor: .top) } } }
        }
        .fanousPage()
        .barTitle(l10n("viewer.post.title"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
            .overlay(alignment: .bottom) { if let actions { ViewerActionToast(actions: actions) } }
        #endif
        .accessibilityIdentifier("post-page")
    }

    static let comments = "post-page-comments"

    private func content(showComments: @escaping () -> Void) -> some View {
        Group {
            #if os(iOS) || os(macOS)
                if let actions {
                    ChannelPostsView(
                        channelID: channelID, actions: actions, postID: postID, showComments: showComments,
                        openVideo: openVideo)
                } else if let post {
                    SectionPostCard(post: post)
                }
            #else
                // Apple TV reads: the whole text and the picture, and the post's video.
                if let post {
                    VStack(alignment: .leading, spacing: 32) {
                        TVPageTitle(l10n("viewer.post.title"))
                        if let picture = post.picture { ThumbnailImage(url: picture).frame(maxWidth: 900) }
                        Text(post.text).fanousFont(.tvBody).foregroundStyle(Fanous.textPrimary).tvReadingText()
                        if let date = post.date(l10n) {
                            Text(date).fanousFont(.tvBody).foregroundStyle(Fanous.textSecondary)
                        }
                        if let video = post.videoId {
                            Button(l10n("viewer.post.watchVideo")) { openVideo(video) }
                                .buttonStyle(FanousButtonStyle(.secondary, textRole: .tvBody))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            #endif
        }
        .padding()
        .frame(maxWidth: Self.width)
        .frame(maxWidth: .infinity)
    }
}
