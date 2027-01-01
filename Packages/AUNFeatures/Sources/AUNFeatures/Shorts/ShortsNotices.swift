import AUNCoreBridge
import AUNDesign
import SwiftUI

/// What the player says in the video's place and over it, and aloud.
extension ViewerShortsView {
    /// What stands in the video's place: it loads, it failed, its channel is blocked, or there is none.
    @ViewBuilder var notice: some View {
        if let playing {
            switch playing.state {
            case .loading: ProgressView()
            case .failed: failure
            case .loaded(let content):
                if isBlocked(content.video) {
                    BlockedChannelCard(
                        channelDisplayName: content.video.displayChannelName(l10n.language)
                            ?? l10n("safety.blockedList.kind.channel"),
                        cardIdentifier: "short-channel-blocked", unblockIdentifier: "short-unblock-channel"
                    ) {
                        ViewerBlockStore.shared.unblockChannel(id: content.video.channelID, name: content.video.channelName)
                    }
                } else if didNotLoad {
                    failure
                }
            }
        } else if feed.failed {
            #if os(tvOS)
                ShortProblem(message: l10n("common.error.load"))
            #else
                ErrorStateView { feed.next() }
            #endif
        } else if feed.saysNothingNew {
            nothingNew
        } else if feed.current == nil, !feed.hasMore {
            Text(l10n("viewer.search.empty")).foregroundStyle(.white)
        } else {
            ProgressView()
        }
    }

    /// The Short was not read, is gone, or does not play.
    private var didNotLoad: Bool {
        guard let playing else { return false }
        return switch playing.state {
        case .loading: false
        case .failed: true
        case .loaded(let content):
            !isBlocked(content.video) && (!content.video.isPlayable || playing.player.phase == .failed)
        }
    }

    #if os(tvOS)
        /// What select does where the video's place says that something did not load.
        var tryAgain: (() -> Void)? {
            if didNotLoad { return retry }
            if playing == nil, feed.failed { return next }
            return nil
        }
    #endif

    /// The Short was read but is not ready to play yet.
    private var isBeingProcessed: Bool {
        guard case .loaded(let content)? = playing?.state else { return false }
        return content.video.isBeingProcessed
    }

    private var failureText: String { l10n(isBeingProcessed ? "watch.notReady" : "viewer.short.failed") }

    private var failure: some View {
        let icon = isBeingProcessed ? "clock" : "exclamationmark.triangle"
        #if os(tvOS)
            return ShortProblem(message: failureText, icon: icon)
        #else
            return ErrorStateView(message: failureText, icon: icon, retryTitle: l10n("viewer.short.retry"), retry: retry)
        #endif
    }

    /// After Next at the end of what is read: the next Short is looked for, or none was found yet.
    @ViewBuilder var listNote: some View {
        if feed.current != nil, feed.awaitsNext {
            Group {
                if feed.saysNothingNew {
                    nothingNew
                } else if feed.failed {
                    note(l10n("common.error.load"))
                } else {
                    ProgressView()
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, fillsThePage ? 64 : 0)
            .allowsHitTesting(false)
        }
    }

    private var nothingNewText: String {
        #if os(iOS)
            l10n("viewer.short.nothingNew.swipe")
        #elseif os(tvOS)
            l10n("viewer.short.nothingNew.remote")
        #else
            l10n("viewer.short.nothingNew")
        #endif
    }

    private var nothingNew: some View { note(nothingNewText) }

    // MARK: Aloud

    /// What a screen reader says as it changes: the focus stays on the video, so nothing else would tell of it.
    var spoken: String? {
        if didNotLoad { return failureText }
        if case .loaded(let content)? = playing?.state, isBlocked(content.video) {
            let name = content.video.displayChannelName(l10n.language) ?? l10n("safety.blockedList.kind.channel")
            return l10n(ViewerBlockStore.shared.text("safety.blocked.channelBanner"), name)
        }
        if playing == nil || feed.awaitsNext {
            if feed.failed { return l10n("common.error.load") }
            if feed.saysNothingNew { return nothingNewText }
            if feed.current == nil, !feed.hasMore { return l10n("viewer.search.empty") }
        }
        return isLoading ? l10n("common.loading") : nil
    }

    private var isLoading: Bool {
        if case .loading? = playing?.state { return true }
        return playing == nil || feed.awaitsNext
    }

    func say() async {
        guard let spoken else { return }
        // Most Shorts are there at once.
        if isLoading { try? await Task.sleep(for: .seconds(1)) }
        if !Task.isCancelled { AccessibilityNotification.Announcement(spoken).post() }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            #if os(tvOS)
                // Read from across the room, as the title under the video.
                .font(.body)
            #else
                .fanousFont(.body)
            #endif
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(FanousScale.spacingMd)
            .background(FanousShape.rounded(12).fill(.black.opacity(0.7)))
            .accessibilityIdentifier("viewer-short-note")
    }
}
