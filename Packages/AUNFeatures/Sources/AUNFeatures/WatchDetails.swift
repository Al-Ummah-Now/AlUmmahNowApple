#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import AUNPlayer
    import SwiftUI
    #if os(iOS)
        import UIKit
    #else
        import AppKit
    #endif

    /// Title, description and chapters. Separate from the player so it can be snapshot-tested.
    struct WatchDetails: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        @Environment(ViewerActions.self) private var actions: ViewerActions?
        @State private var confirmBlockChannel = false
        @State private var linkCopied = false
        @State private var reporting: ReportSubject?
        let content: WatchContent
        let webBaseURL: URL
        var share: (() -> URL?)?
        /// Off where the page shows the chapters elsewhere (under the player, beside these details).
        var showsChapters = true
        /// Opens the channel's page from the channel row; nil where the catalog has no channel pages.
        var collections: (any ViewerCollectionsServing)?
        var openVideo: (String) -> Void = { _ in }
        let seek: (Chapter) -> Void

        private var blockStore: ViewerBlockStore { .shared }
        private var channelName: String? { content.video.channelName }
        private var channelID: String? {
            let trimmed = content.video.channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        private var blockLabel: String? {
            if let channelName, !channelName.isEmpty { return channelName }
            return channelID != nil ? l10n("safety.blockedList.kind.channel") : nil
        }
        private var isBlocked: Bool { blockStore.isChannelBlocked(id: content.video.channelID, name: channelName) }
        /// A channel the signed-in account manages: its own video, so no Report or Block (the website's rule).
        private var isOwn: Bool { ViewerOwnershipStore.shared.ownership.ownsChannel(content.video.channelID) }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(content.video.displayTitle(l10n.language))
                            .fanousFont(.title)
                            .fontWeight(.bold)
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityIdentifier("watch-title")
                        Text(metadata).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("watch-meta")
                        // The full date with the Hijri date beside it, while the viewer shows Hijri dates (spec 21.2).
                        if let date = content.video.dateCreated,
                            let hijri = IslamicPreferences.shared.hijriText(for: date, l10n)
                        {
                            Text(
                                DisplayFormat.meta(
                                    [DisplayFormat.longDay(date, l10n.language), hijri].map(DisplayFormat.unbroken),
                                    l10n.language)
                            )
                            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("watch-date")
                        }
                    }
                    Spacer(minLength: 0)
                    Menu {
                        if let share {
                            Button {
                                guard let url = share() else { return }
                                #if os(iOS)
                                    UIPasteboard.general.string = url.absoluteString
                                #else
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                #endif
                                linkCopied = true
                            } label: {
                                Label(l10n("watch.copyLink"), systemImage: "link")
                            }
                            .accessibilityIdentifier("watch-copy-link")
                        }
                        // Never on your own video or channel: no Report and no Block there.
                        if !isOwn {
                            ReportMenuItems(
                                videoID: content.video.id, channelID: channelID, webBaseURL: webBaseURL, actions: actions,
                                reporting: $reporting)
                            if blockLabel != nil, !isBlocked {
                                Button {
                                    confirmBlockChannel = true
                                } label: {
                                    Label(l10n("safety.block.channel"), systemImage: "hand.raised.slash")
                                }
                                .accessibilityIdentifier("block-channel")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(Fanous.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel(l10n("safety.moreActions"))
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("watch-actions-menu")
                }
                if let actions {
                    WatchActionBar(video: content.video, actions: actions, collections: collections, openVideo: openVideo)
                } else {
                    WatchChannelRow(video: content.video, collections: collections, openVideo: openVideo)
                }
                let description = content.video.displayDescription(l10n.language)
                if !description.isEmpty {
                    Text(description).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(FanousScale.spacingLg)
                        .fanousMaterial(.card) { .rounded($0.lg) }
                        .accessibilityIdentifier("watch-description")
                }
                if showsChapters, !content.chapters.isEmpty { ChapterList(chapters: content.chapters, seek: seek) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .alert(l10n("watch.linkCopied"), isPresented: $linkCopied) {
                Button(l10n("common.dismiss"), role: .cancel) {}
            }
            .sheet(item: $reporting) { subject in
                if let actions { ReportSheet(subject: subject, actions: actions) }
            }
            .sheet(isPresented: $confirmBlockChannel) {
                if let label = blockLabel {
                    ViewerBlockConfirmSheet(
                        title: l10n("safety.block.channelTitle", label),
                        message: l10n("safety.block.channelMessage")
                    ) {
                        blockStore.blockChannel(id: content.video.channelID, name: channelName ?? "")
                    }
                }
            }
        }

        /// The views under the title; the channel has its own row below it.
        private var metadata: String {
            let views = DisplayFormat.viewerViews(content.video.views, l10n)
            return DisplayFormat.meta([views], l10n.language)
        }
    }
#endif
