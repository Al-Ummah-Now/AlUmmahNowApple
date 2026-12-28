import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The sizes of the row, larger on Apple TV.
private enum RowMetrics {
    #if os(tvOS)
        static let avatar: CGFloat = 132
        static let item: CGFloat = 220
        static let spacing: CGFloat = 28
        static let dot: CGFloat = 26
        static let inset: CGFloat = 14
    #else
        static let avatar: CGFloat = 64
        static let item: CGFloat = 92
        static let spacing: CGFloat = 8
        static let dot: CGFloat = 16
        static let inset: CGFloat = 4
    #endif
    static let fade: CGFloat = 36
}

/// The viewer's channels above the videos: one row that scrolls sideways, and ends in All subscriptions.
struct SubscribedChannelsRow<Channel: View, All: View>: View {
    @Environment(\.l10n) private var l10n
    let model: SubscribedChannelsRowModel
    /// The page's own margin; the row itself runs to the screen's edges.
    let inset: CGFloat
    @ViewBuilder let channelPage: (SubscribedChannel) -> Channel
    @ViewBuilder let allPage: () -> All

    var body: some View {
        if !model.hasNone {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                heading.padding(.horizontal, inset)
                if model.phase == .failed {
                    failure.padding(.horizontal, inset)
                } else {
                    SubscribedChannelsScroller(
                        inset: inset, ids: model.channels.map(\.id), isLoading: model.phase == .loading
                    ) { items }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("subscribed-channels")
        }
    }

    private var heading: some View {
        NavigationLink {
            allPage()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                Text(l10n("viewer.subscriptions.channels")).liveFont(.title)
                    .foregroundStyle(Fanous.textPrimary)
                if model.phase == .loaded {
                    Text(DisplayFormat.counted(model.count, "count.channels", l10n)).liveFont(.label)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("subscribed-channels-count")
                }
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
            }
            #if os(tvOS)
                .padding(.horizontal, 20).padding(.vertical, 10)
            #else
                .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        #if os(tvOS)
            .buttonStyle(TVRowButtonStyle())
            .padding(.leading, -20)
        #else
            .buttonStyle(.plain)
        #endif
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(l10n("viewer.subscriptions.all"))
        .accessibilityIdentifier("subscribed-channels-heading")
    }

    private var failure: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingLg) { failureParts }
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) { failureParts }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscribed-channels-failed")
    }

    @ViewBuilder private var failureParts: some View {
        Text(l10n("viewer.subscriptions.channelsFailed")).liveFont(.body).foregroundStyle(Fanous.textSecondary)
        Button(l10n("common.retry")) { Task { await model.load() } }
            .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
            .accessibilityIdentifier("subscribed-channels-retry")
    }

    @ViewBuilder private var items: some View {
        if model.phase == .loading {
            ForEach(0..<8, id: \.self) { _ in SubscribedChannelPlaceholder() }
                .accessibilityHidden(true)
        } else {
            ForEach(model.channels) { channel in
                NavigationLink {
                    channelPage(channel)
                } label: {
                    SubscribedChannelItem(channel: channel)
                }
                .buttonStyle(SubscribedChannelButtonStyle())
                .accessibilityLabel(channel.spoken(l10n))
                .accessibilityIdentifier("subscribed-channel-\(channel.id)")
            }
            if model.moreFailed {
                Button {
                    Task { await model.loadMore() }
                } label: {
                    SubscribedChannelAction(title: l10n("common.retry"), symbol: "arrow.clockwise")
                }
                .buttonStyle(SubscribedChannelButtonStyle())
                .accessibilityIdentifier("subscribed-channels-more-retry")
            } else if model.hasMore {
                SubscribedChannelPlaceholder()
                    .accessibilityHidden(true)
                    // Asked again after each page, for as long as the end of the row is in view.
                    .task(id: model.channels.count) { await model.loadMore() }
            }
        }
        NavigationLink {
            allPage()
        } label: {
            SubscribedChannelAction(title: l10n("viewer.subscriptions.all"), symbol: "square.grid.2x2")
        }
        .buttonStyle(SubscribedChannelButtonStyle())
        .id(SubscribedChannelsEnd.id)
        .accessibilityIdentifier("subscribed-channels-all")
    }
}

/// Where the row ends, for the buttons that scroll it.
private enum SubscribedChannelsEnd { static let id = "subscribed-channels-end" }

extension SubscribedChannel {
    /// What VoiceOver says: the name, and that it is live or has new videos.
    func spoken(_ l10n: L10n) -> String {
        let name = displayName(l10n.language)
        return switch (isLive, hasNew) {
        case (true, true): l10n("viewer.subscriptions.spoken.liveNew", name)
        case (true, false): l10n("viewer.subscriptions.spoken.live", name)
        case (false, true): l10n("viewer.subscriptions.spoken.new", name)
        case (false, false): name
        }
    }
}

/// The picture with its Live mark and new dot.
struct SubscribedChannelAvatar: View {
    @Environment(\.l10n) private var l10n
    let channel: SubscribedChannel
    let size: CGFloat
    let dot: CGFloat
    /// How far the Live mark hangs under the picture.
    var drop: CGFloat = 0.1

    var body: some View {
        AvatarView(name: channel.displayName(l10n.language), url: channel.avatarURL, size: size)
            .overlay {
                if channel.isLive {
                    Circle().strokeBorder(Fanous.part(\.badgeLiveBg), lineWidth: max(2, size / 28))
                }
            }
            .overlay(alignment: .bottom) {
                if channel.isLive { LiveTag(text: l10n("live.now"), isLive: true).fixedSize().offset(y: size * drop) }
            }
            .overlay(alignment: .topTrailing) {
                if channel.hasNew {
                    Circle().fill(Fanous.accent)
                        .overlay { Circle().strokeBorder(Fanous.background, lineWidth: dot / 7) }
                        .frame(width: dot, height: dot)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct SubscribedChannelItem: View {
    @Environment(\.l10n) private var l10n
    let channel: SubscribedChannel

    var body: some View {
        SubscribedChannelCell(title: channel.displayName(l10n.language)) {
            SubscribedChannelAvatar(channel: channel, size: RowMetrics.avatar, dot: RowMetrics.dot)
        }
    }
}

/// An item that is not a channel: All subscriptions, or Try again.
private struct SubscribedChannelAction: View {
    let title: String
    let symbol: String

    var body: some View {
        SubscribedChannelCell(title: title) {
            Image(systemName: symbol)
                .font(.system(size: RowMetrics.avatar * 0.34, weight: .medium))
                .foregroundStyle(Fanous.accent)
                .frame(width: RowMetrics.avatar, height: RowMetrics.avatar)
                .background { Circle().fill(Fanous.surfaceRaised) }
                .overlay { Circle().strokeBorder(Fanous.outline, lineWidth: 1) }
        }
    }
}

private struct SubscribedChannelPlaceholder: View {
    var body: some View {
        SubscribedChannelCell(title: "") {
            SkeletonBlock().clipShape(Circle()).frame(width: RowMetrics.avatar, height: RowMetrics.avatar)
        }
    }
}

/// A picture with a name of at most two lines under it. Every cell is as tall, so the row does not move as it loads.
private struct SubscribedChannelCell<Picture: View>: View {
    @ScaledMetric(relativeTo: .caption) private var width = RowMetrics.item
    let title: String
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            picture()
            ZStack(alignment: .top) {
                Text(verbatim: " \n ").lineLimit(2, reservesSpace: true).hidden()
                name
            }
            .liveFont(.caption)
            .foregroundStyle(Fanous.textPrimary)
            .multilineTextAlignment(.center)
        }
        .frame(width: min(width, RowMetrics.item * 1.8))
        .padding(.top, RowMetrics.inset)
        .contentShape(Rectangle())
    }

    /// Two lines break between words. A word wider than the row's column would be cut in the middle and go on in the
    /// next line, so such a name takes one line that ends in an ellipsis.
    private var name: some View {
        ViewThatFits(in: .horizontal) {
            ZStack(alignment: .top) {
                Text(longestWord).lineLimit(1).fixedSize().hidden()
                Text(title).lineLimit(2).frame(idealWidth: 0, maxWidth: .infinity)
            }
            Text(title).lineLimit(1)
        }
    }

    private var longestWord: String {
        title.split { $0.isWhitespace }.map(String.init).max { $0.count < $1.count } ?? ""
    }
}

private struct SubscribedChannelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if os(tvOS)
            TVRowButtonStyle().makeBody(configuration: configuration)
        #else
            configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
        #endif
    }
}

/// The sideways scroll. More channels past an edge fade out there, and a Mac or iPad has a button to go on; on Apple TV
/// the next channel is partly in view and the remote moves along.
private struct SubscribedChannelsScroller<Items: View>: View {
    let inset: CGFloat
    let ids: [String]
    let isLoading: Bool
    @ViewBuilder let items: () -> Items

    var body: some View {
        #if os(tvOS)
            ScrollView(.horizontal) { strip }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .focusSection()
        #else
            SubscribedChannelsPager(ids: ids + [SubscribedChannelsEnd.id]) { strip }
        #endif
    }

    private var strip: some View {
        Group {
            // The few waiting circles are laid out at once: a lazy row guesses its width, and in Arabic began past its start.
            if isLoading {
                HStack(alignment: .top, spacing: RowMetrics.spacing) { items() }
            } else {
                LazyHStack(alignment: .top, spacing: RowMetrics.spacing) { items() }
            }
        }
        #if !os(tvOS)
                .scrollTargetLayout()
        #endif
        .padding(.horizontal, max(FanousScale.spacingSm, inset - (RowMetrics.item - RowMetrics.avatar) / 2))
        .padding(.bottom, FanousScale.spacingSm)
        // A lazy row is as tall as the space it is offered; its cells are all of one height.
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if !os(tvOS)
    private struct SubscribedChannelsPager<Strip: View>: View {
        /// What is past each side, in the reading direction.
        private struct Hidden: Equatable {
            var before = false
            var after = false
        }
        private struct Span: Equatable {
            var min: CGFloat = 0
            var max: CGFloat = 0
        }

        @Environment(\.l10n) private var l10n
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        #if os(iOS)
            @Environment(\.horizontalSizeClass) private var widthClass
        #endif
        @State private var hidden = Hidden()
        @State private var frame = Span()
        @State private var middle: String?
        let ids: [String]
        @ViewBuilder let strip: () -> Strip

        var body: some View {
            ScrollView(.horizontal) {
                strip()
                    .onGeometryChange(for: Hidden.self) { [frame, direction] proxy in
                        Self.hidden(proxy.frame(in: .global), in: frame, direction)
                    } action: {
                        hidden = $0
                    }
            }
            // With a mouse a Mac draws a bar for `hidden`; the row has its own buttons.
            .scrollIndicators(.never)
            .scrollPosition(id: $middle, anchor: .center)
            .onGeometryChange(for: Span.self) { proxy in
                let frame = proxy.frame(in: .global)
                return Span(min: frame.minX, max: frame.maxX)
            } action: {
                frame = $0
            }
            .mask { edges }
            .overlay {
                if hasButtons {
                    HStack {
                        if hidden.before { button(forward: false) }
                        Spacer(minLength: 0)
                        if hidden.after { button(forward: true) }
                    }
                    .padding(.horizontal, FanousScale.spacingSm)
                    // Beside the pictures, not the names under them.
                    .padding(.bottom, 44)
                }
            }
            #if os(macOS)
                .onMoveCommand { move in
                    switch move {
                    case .left: turn(forward: direction == .rightToLeft)
                    case .right: turn(forward: direction == .leftToRight)
                    default: break
                    }
                }
            #endif
        }

        /// `.global` is measured from the screen's left in both reading directions.
        private nonisolated static func hidden(_ content: CGRect, in frame: Span, _ direction: LayoutDirection) -> Hidden {
            guard frame.max > frame.min else { return Hidden() }
            let left = content.minX < frame.min - 1
            let right = content.maxX > frame.max + 1
            return direction == .rightToLeft ? Hidden(before: right, after: left) : Hidden(before: left, after: right)
        }

        private var edges: some View {
            HStack(spacing: 0) {
                LinearGradient(colors: [hidden.before ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: RowMetrics.fade)
                Color.black
                LinearGradient(colors: [.black, hidden.after ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: RowMetrics.fade)
            }
        }

        private var hasButtons: Bool {
            #if os(iOS)
                widthClass == .regular
            #else
                true
            #endif
        }

        private func button(forward: Bool) -> some View {
            Button {
                turn(forward: forward)
            } label: {
                Image(systemName: forward ? "chevron.forward" : "chevron.backward")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Fanous.textPrimary)
                    .frame(width: 44, height: 44)
                    .background { Circle().fill(Fanous.surfaceRaised) }
                    .overlay { Circle().strokeBorder(Fanous.outline, lineWidth: 1) }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n(forward ? "viewer.subscriptions.next" : "viewer.subscriptions.previous"))
            .accessibilityIdentifier(forward ? "subscribed-channels-next" : "subscribed-channels-previous")
        }

        /// Moves by what is in view, less one channel, so the last one seen is still there.
        private func turn(forward: Bool) {
            guard !ids.isEmpty else { return }
            let inView = max(2, Int((frame.max - frame.min) / (RowMetrics.item + RowMetrics.spacing)))
            let now = middle.flatMap(ids.firstIndex) ?? (forward ? (inView - 1) / 2 : ids.count - 1)
            let target = now + (forward ? 1 : -1) * (inView - 1)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: FanousScale.durationSlow)) {
                middle = ids[min(max(target, 0), ids.count - 1)]
            }
        }
    }
#endif
