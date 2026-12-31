import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ShortCommentsView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @State private var comments: [ViewerShortComment] = []
    @State private var cursor: String?
    @State private var disabled = false
    @State private var loading = true
    @State private var failed = false
    @State private var request = 0

    let id: String
    let service: any ViewerShortEngagementServing

    #if os(macOS)
        /// The comments as in the sheet of a video's comments: on the page itself, without a list's rows.
        private var page: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    ForEach(comments) { comment in
                        let name =
                            comment.author.displayNameLocalized?.value(
                                for: l10n.language, fallback: comment.author.displayName) ?? comment.author.displayName
                        HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                            AvatarView(name: name, url: comment.author.avatarUrl, ring: false)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(name).fanousFont(.caption).fontWeight(.semibold).lineLimit(1)
                                    if let role = comment.role { CommentRoleBadge(role: role) }
                                }
                                Text(comment.text).fanousFont(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .foregroundStyle(Fanous.textPrimary)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("short-comment-\(comment.id)")
                    }
                    pageEnd.fanousFont(.body).buttonStyle(FanousButtonStyle(.secondary))
                }
                .padding(FanousScale.spacingLg)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fanousPage()
            .macSheetTitle(l10n("viewer.short.comments"))
            .macSheetDone(l10n("common.done"), id: "short-comments-done") { dismiss() }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            .frame(minWidth: 460, minHeight: 360)
        }
    #else
        private var rowGround: some View {
            #if os(tvOS)
                Color.clear
            #else
                Rectangle().fill(Fanous.surfaceRaised)
            #endif
        }

        private var page: some View {
            NavigationStack {
                List {
                    #if os(tvOS)
                        TVPageTitle(l10n("viewer.short.comments"))
                        Button(l10n("common.done")) { dismiss() }
                    #endif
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
                        .listRowBackground(rowGround)
                    }
                    pageEnd
                        .listRowBackground(rowGround)
                }
                // The theme's page and raised rows, as the blocked list, not the system's grey grouped list.
                .tint(Fanous.link)
                #if os(tvOS)
                    // The focus of a row keeps clear of the sheet's edges.
                    .padding(.horizontal, FanousScale.spacingLg)
                #endif
                .fanousListPage()
                .barTitle(l10n("viewer.short.comments"))
                #if os(iOS)
                    // A sheet's large title never shows on the dark header; inline, the header draws it.
                    .navigationBarTitleDisplayMode(.inline)
                    .fanousHeaderBar(title: l10n("viewer.short.comments"))
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(l10n("common.done")) { dismiss() }
                        }
                    }
                #endif
            }
        }
    #endif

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
                let page = try await service.videoComments(id: id, cursor: cursor)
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
