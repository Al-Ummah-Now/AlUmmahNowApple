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

    private var rowGround: some View {
        #if os(tvOS)
            Color.clear
        #else
            Rectangle().fill(Fanous.surfaceRaised)
        #endif
    }

    private func stack(@ViewBuilder _ content: () -> some View) -> some View {
        #if os(tvOS)
            NavigationStack(root: content)
        #else
            SheetStack(content: content)
        #endif
    }

    var body: some View {
        stack {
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
                Group {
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
                .listRowBackground(rowGround)
            }
            // The theme's page and raised rows, as the blocked list, not the system's grey grouped list.
            .tint(Fanous.link)
            #if os(tvOS)
                // The focus of a row keeps clear of the sheet's edges.
                .padding(.horizontal, FanousScale.spacingLg)
            #endif
            .fanousListPage()
            #if os(macOS)
                .macSheetTitle(l10n("viewer.short.comments"))
                .macSheetDone(l10n("common.done"), id: "short-comments-done") { dismiss() }
            #else
                .barTitle(l10n("viewer.short.comments"))
            #endif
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
        #if os(macOS)
            .frame(minWidth: 460, minHeight: 360)
        #endif
        .task(id: request) {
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
