import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(iOS) || os(macOS)
    /// What Comments opens on a Short: what the normal page has under the video (the description, and Watch later), then the
    /// same comments as there, to read and to write.
    struct ShortCommentsSheet: View {
        @Environment(\.l10n) private var l10n
        let video: Video
        let actions: ViewerActions

        private var description: String { video.displayDescription(l10n.language) }

        var body: some View {
            CommentsSheet(videoID: video.id, actions: actions) {
                if !description.isEmpty {
                    Text(description)
                        .fanousFont(.body)
                        .foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("short-description")
                }
                if !actions.isHidden(.save) { ShortWatchLater(videoID: video.id, actions: actions) }
            }
        }
    }

    /// Watch later as a tick, as in the Save sheet. A guest signs in first.
    private struct ShortWatchLater: View {
        @Environment(\.l10n) private var l10n
        @State private var isSaved = false
        @State private var isBusy = false
        let videoID: String
        let actions: ViewerActions

        var body: some View {
            CheckRow(title: l10n("duplicates.watchLater"), isOn: isSaved) { Task { await toggle() } }
                .disabled(isBusy)
                .accessibilityIdentifier("short-watch-later")
                .task(id: actions.isSignedIn) { await read() }
        }

        private func read() async {
            guard actions.isSignedIn, let saved = try? await actions.library.isInWatchLater(videoID: videoID) else { return }
            isSaved = saved
        }

        private func toggle() async {
            guard !isBusy else { return }
            isBusy = true
            defer { isBusy = false }
            let wasSignedIn = actions.isSignedIn
            guard await actions.ensureSignedIn() else { return }
            // Only now is it known whether the account has it already; the press means to save it.
            let saved = wasSignedIn ? !isSaved : true
            do {
                try await actions.library.setWatchLater(saved, videoID: videoID)
                isSaved = saved
            } catch {
                await actions.failed(error, .save)
            }
        }
    }
#else
    /// Apple TV reads them: the description, then the comments.
    struct ShortCommentsView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var comments: [ViewerShortComment] = []
        @State private var cursor: String?
        @State private var disabled = false
        @State private var loading = true
        @State private var failed = false
        @State private var request = 0

        let video: Video
        let service: any ViewerShortEngagementServing
        private var description: String { video.displayDescription(l10n.language) }

        private var page: some View {
            NavigationStack {
                List {
                    TVPageTitle(l10n("viewer.short.comments"))
                    Button(l10n("common.done")) { dismiss() }
                    if !description.isEmpty {
                        Section {
                            Text(description)
                                .fanousFont(.body)
                                .foregroundStyle(Fanous.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .tvReadingRow()
                                .accessibilityIdentifier("short-description")
                                .listRowBackground(Color.clear)
                        }
                    }
                    ForEach(comments) { comment in
                        HStack(alignment: .top, spacing: 12) {
                            ThumbnailImage(url: comment.author.avatarUrl, corners: 0, aspectRatio: 1)
                                .frame(width: 36, height: 36)
                                .clipShape(Circle())
                            VStack(alignment: .leading) {
                                Text(
                                    comment.author.displayNameLocalized?.value(
                                        for: l10n.language, fallback: comment.author.displayName) ?? comment.author.displayName
                                )
                                .font(.headline)
                                .foregroundStyle(Fanous.textPrimary)
                                if let role = comment.role { CommentRoleBadge(role: role) }
                                Text(comment.text)
                                    .foregroundStyle(Fanous.textPrimary)
                            }
                        }
                        .tvReadingRow()
                        .listRowBackground(Color.clear)
                    }
                    pageEnd
                        .listRowBackground(Color.clear)
                }
                .tint(Fanous.link)
                // The focus of a row keeps clear of the sheet's edges.
                .padding(.horizontal, FanousScale.spacingLg)
                .fanousListPage()
                .barTitle(l10n("viewer.short.comments"))
            }
        }

        /// Under the comments: the page is loading, failed, has more or has none.
        @ViewBuilder private var pageEnd: some View {
            if loading {
                ProgressView()
            } else if failed {
                Button(l10n("common.retry")) { request += 1 }
            } else if cursor?.isEmpty == false {
                Button(l10n("playlistSuggest.loadMore")) { request += 1 }
            } else if comments.isEmpty {
                Text(l10n(disabled ? "viewer.short.commentsOff" : "viewer.short.noComments"))
                    .foregroundStyle(Fanous.textSecondary)
            }
        }

        var body: some View {
            page.task(id: request) {
                loading = true
                failed = false
                defer { loading = false }
                do {
                    let page = try await service.videoComments(id: video.id, cursor: cursor)
                    try Task.checkCancellation()
                    var ids = Set(comments.map(\.id))
                    comments.append(contentsOf: page.comments.filter { ids.insert($0.id).inserted })
                    cursor = page.nextCursor == cursor ? nil : page.nextCursor
                    disabled = page.commentSettings == "off"
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
    }
#endif
