import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

/// The column of the tall player: like, comments, share, what the layout adds, and More at the end.
struct ShortButtons<Extra: View>: View {
    @Environment(\.l10n) private var l10n
    @Environment(ViewerActions.self) private var actions: ViewerActions?
    @State private var blocking = false
    #if os(tvOS)
        @State private var comments = false
        @State private var sharing = false
        @State private var reporting: ViewerReportRequest?
    #else
        @Environment(ShortSheets.self) private var sheets: ShortSheets?
    #endif

    let video: Video
    let player: PlayerController?
    let engagement: (any ViewerShortEngagementServing)?
    let environment: AppEnvironment
    let liked: Bool
    let likesCount: Int?
    let reactionReady: Bool
    /// On the picture itself: white in dark circles.
    let isOverVideo: Bool
    /// In one row without the counts, on a phone on its side; a screen reader still says them.
    let isRow: Bool
    let onReaction: (Bool, Int) -> Void
    let onBlock: () -> Void
    /// A sheet opened over the player, or closed.
    let onCover: (Bool) -> Void
    @ViewBuilder let extra: () -> Extra

    private var isCovering: Bool {
        #if os(tvOS)
            comments || blocking || sharing || reporting != nil
        #else
            blocking || sheets?.open != nil
        #endif
    }

    var body: some View {
        ShortColumn(spacing: FanousScale.spacingMd, isRow: isRow) {
            if let engagement {
                ShortLikeButton(
                    id: video.id, engagement: engagement, liked: liked, count: likesCount ?? video.likesCount,
                    ready: reactionReady, isOverVideo: isOverVideo, hidesCount: isRow, onReaction: onReaction)
                Button {
                    #if os(tvOS)
                        comments = true
                    #else
                        sheets?.open = .comments(video)
                    #endif
                } label: {
                    ShortButtonLabel(
                        icon: "text.bubble", title: l10n("viewer.short.comments"),
                        value: DisplayFormat.compact(Double(video.commentsCount), l10n.language), isOverVideo: isOverVideo,
                        hidesValue: isRow)
                }
                .shortColumnButton()
                .accessibilityIdentifier("viewer-short-comments")
                #if os(tvOS)
                    .sheet(isPresented: $comments) { ShortCommentsView(video: video, service: engagement) }
                #endif
            }
            if let url = shareURL { share(url) }
            extra()
            if !choices.isEmpty { more }
        }
        .onChange(of: isCovering, initial: true) { _, covers in onCover(covers) }
        #if os(iOS) || os(macOS)
            .buttonStyle(.plain)
            .sheet(isPresented: $blocking) { blockSheet }
        #else
            .buttonStyle(.borderless)
            .fullScreenCover(item: $reporting) { request in TVReportPage(request: request) { reporting = nil } }
            .fullScreenCover(isPresented: $blocking) { blockSheet }
        #endif
    }

    private var choices: [ShortChoice] {
        #if os(tvOS)
            let canSave = false
        #else
            let canSave = actions.map { !$0.isHidden(.save) } ?? false
        #endif
        return ShortChoice.list(
            isOwn: ViewerOwnershipStore.shared.ownership.ownsChannel(video.channelID), hasChannel: channelName != nil,
            hasCaptions: player?.item?.subtitles.isEmpty == false, canSave: canSave,
            qualities: player?.qualityOptions.count ?? 0)
    }

    private var channelName: String? {
        if let name = video.displayChannelName(l10n.language), !name.isEmpty { return name }
        return video.channelID?.isEmpty == false ? l10n("safety.blockedList.kind.channel") : nil
    }

    private var blockSheet: some View {
        ViewerBlockConfirmSheet(
            title: l10n("safety.block.channelTitle", channelName ?? ""),
            message: l10n(ViewerBlockStore.shared.text("safety.block.channelMessage")),
            onConfirm: onBlock)
    }

    private var more: some View {
        Menu {
            ForEach(choices, id: \.self) { choice in
                switch choice {
                case .report: report
                case .block:
                    Button {
                        blocking = true
                    } label: {
                        Label(l10n("safety.block.channel"), systemImage: "hand.raised.slash")
                    }
                    .accessibilityIdentifier("block-channel")
                case .captions:
                    if let player {
                        Menu {
                            SubtitleChoices(controller: player)
                        } label: {
                            Label(l10n("player.subtitles"), systemImage: "captions.bubble")
                        }
                        .accessibilityIdentifier("viewer-short-captions")
                    }
                case .save:
                    #if !os(tvOS)
                        Button {
                            Task { if await actions?.ensureSignedIn() == true { sheets?.open = .save(video.id) } }
                        } label: {
                            Label(l10n("viewer.actions.save"), systemImage: "text.badge.plus")
                        }
                        .accessibilityIdentifier("viewer-short-save")
                    #endif
                case .quality:
                    if let player {
                        Menu {
                            QualityChoices(controller: player)
                        } label: {
                            Label(l10n("player.quality"), systemImage: "slider.horizontal.3")
                        }
                        .accessibilityIdentifier("viewer-short-quality")
                    }
                }
            }
        } label: {
            ShortButtonLabel(icon: "ellipsis", title: l10n("viewer.more.title"), isOverVideo: isOverVideo)
        }
        // In the order written, also when the menu opens upwards.
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        #if os(tvOS)
            .menuStyle(.button)
        #endif
        .shortColumnButton()
        .accessibilityIdentifier("viewer-short-more")
    }

    @ViewBuilder private var report: some View {
        #if os(tvOS)
            Button {
                reporting = .video(id: video.id, language: l10n.language.rawValue, webBaseURL: environment.webBaseURL)
            } label: {
                Label(l10n("safety.report.video"), systemImage: "flag")
            }
            .accessibilityIdentifier("tv-report-video")
        #else
            ReportMenuItems(
                videoID: video.id, channelID: video.channelID, webBaseURL: environment.webBaseURL, actions: actions,
                reporting: Binding(get: { nil }, set: { sheets?.open = $0.map { .report($0) } }))
        #endif
    }

    @ViewBuilder private func share(_ url: URL) -> some View {
        let label = ShortButtonLabel(icon: "square.and.arrow.up", title: l10n("common.share"), isOverVideo: isOverVideo)
        #if os(tvOS)
            Button {
                sharing = true
            } label: {
                label
            }
            .shortColumnButton()
            .accessibilityIdentifier("viewer-short-share")
            .fullScreenCover(isPresented: $sharing) {
                VStack(spacing: 24) {
                    if let qr = TVReportPage.qrImage(for: url.absoluteString) {
                        Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(width: 360, height: 360)
                    }
                    Text(verbatim: url.absoluteString)
                    Button(l10n("common.done")) { sharing = false }
                }
            }
        #else
            ShareLink(item: url) { label }
                .accessibilityIdentifier("viewer-short-share")
        #endif
    }

    private var shareURL: URL? {
        let fallback = environment.webBaseURL.appending(path: l10n.language.rawValue)
            .appending(path: "shorts").appending(component: video.id)
        return ShortLinks.shareURL(
            for: .short(video.id), siteOrigin: environment.apiBaseURL, fallback: fallback,
            language: l10n.language, isPrivate: video.isPrivate)
    }
}

/// What More holds for a Short, in this order. What does not apply is left out.
enum ShortChoice: CaseIterable, Hashable {
    case report, block, captions, save, quality

    /// `isOwn`: a channel the viewer manages has no Report and no Block, as on the normal page.
    static func list(isOwn: Bool, hasChannel: Bool, hasCaptions: Bool, canSave: Bool, qualities: Int) -> [ShortChoice] {
        allCases.filter { choice in
            switch choice {
            case .report: !isOwn
            case .block: !isOwn && hasChannel
            case .captions: hasCaptions
            case .save: canSave
            case .quality: qualities > 1
            }
        }
    }
}

private struct ShortLikeButton: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.viewerSubscriptionSession) private var session
    @State private var busy = false
    @State private var error: String?
    let id: String
    let engagement: any ViewerShortEngagementServing
    let liked: Bool
    let count: Int
    let ready: Bool
    let isOverVideo: Bool
    let hidesCount: Bool
    let onReaction: (Bool, Int) -> Void

    var body: some View {
        Button {
            Task { await react() }
        } label: {
            ShortButtonLabel(
                icon: liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                title: l10n(liked ? "viewer.short.unlike" : "viewer.short.like"),
                value: DisplayFormat.compact(Double(count), l10n.language), isOverVideo: isOverVideo, hidesValue: hidesCount)
        }
        .shortColumnButton()
        .disabled(!ready || busy)
        .accessibilityAddTraits(liked ? .isSelected : [])
        .accessibilityIdentifier("viewer-short-like")
        .fanousAlert(
            error.map { l10n($0) } ?? "",
            isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } })
        ) {
            Button(l10n("common.done")) { error = nil }
        }
    }

    @MainActor private func react() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await engagement.setVideoLike(id: id, liked: !liked)
            onReaction(!liked, updated ?? max(0, count + (liked ? -1 : 1)))
        } catch CoreError.signInRequired {
            if let requestSignIn = session.requestSignIn { requestSignIn() } else { error = "viewer.short.likeSignIn" }
        } catch {
            self.error = "viewer.short.likeFailed"
        }
    }
}

struct ShortButtonLabel: View {
    let icon: String
    let title: String
    var value: String?
    let isOverVideo: Bool
    var hidesValue = false
    /// The round button's size.
    static let overVideo: CGFloat = 48

    var body: some View {
        VStack(spacing: 4) {
            if isOverVideo {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                    .frame(width: Self.overVideo, height: Self.overVideo)
                    .background(Circle().fill(.black.opacity(0.45)))
            } else {
                Image(systemName: icon).font(.title2).frame(minHeight: 28)
            }
            if let value, !hidesValue { Text(value).font(.caption.monospacedDigit()).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(isOverVideo ? AnyShapeStyle(.white) : AnyShapeStyle(Fanous.textPrimary))
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
    }
}
