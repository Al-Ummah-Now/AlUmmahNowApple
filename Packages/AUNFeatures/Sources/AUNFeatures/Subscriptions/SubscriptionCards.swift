import AUNCoreBridge
import AUNDesign
import SwiftUI

private extension SubscribedChannel {
    @MainActor func subscribers(_ l10n: L10n) -> String? {
        subscribersCount.flatMap { $0 > 0 ? DisplayFormat.subscribers($0, l10n) : nil }
    }

    /// When its newest video came, new or not.
    @MainActor func newest(_ l10n: L10n) -> String? {
        latestVideoAt?.value.map {
            l10n(
                hasNew ? "viewer.subscriptions.newVideo" : "viewer.subscriptions.latestVideo",
                DisplayFormat.published($0, to: .now, l10n.language, unitsStyle: .full))
        }
    }

    var shownHandle: String? { handle.flatMap { $0.isEmpty ? nil : $0.hasPrefix("@") ? $0 : "@" + $0 } }
}

private enum CardMetrics {
    #if os(tvOS)
        static let picture: CGFloat = 170
        static let rowPicture: CGFloat = 100
        static let dot: CGFloat = 30
    #else
        static let picture: CGFloat = 92
        static let rowPicture: CGFloat = 52
        static let dot: CGFloat = 18
    #endif
}

struct SubscriptionCard: View {
    @Environment(\.l10n) private var l10n
    let channel: SubscribedChannel
    let open: (String) -> Void
    let unsubscribe: () -> Void

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            NavigationLink {
                SubscribedChannelPage(channel: channel, open: open)
            } label: {
                VStack(spacing: FanousScale.spacingMd) {
                    SubscribedChannelAvatar(channel: channel, size: CardMetrics.picture, dot: CardMetrics.dot)
                    // The room of two lines and a count, so the cards beside it are as tall
                    ZStack(alignment: .top) {
                        words(" \n ", " ", reserve: true).hidden()
                        words(channel.displayName(l10n.language), channel.subscribers(l10n) ?? " ", reserve: false)
                    }
                    .multilineTextAlignment(.center)
                }
                .padding([.top, .horizontal], FanousScale.spacingMd)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .subscriptionLink()
            .accessibilityLabel(channel.spoken(l10n))
            .accessibilityValue(channel.subscribers(l10n) ?? "")
            .accessibilityIdentifier("subscription-open-\(channel.id)")
            SubscribedButton(channel: channel, compact: false, action: unsubscribe)
        }
        .padding(.bottom, FanousScale.spacingMd)
        .frame(maxWidth: .infinity)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscription-\(channel.id)")
    }

    private func words(_ name: String, _ subscribers: String, reserve: Bool) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: name).liveFont(.label).fontWeight(.semibold)
                .foregroundStyle(Fanous.textPrimary)
                .lineLimit(2, reservesSpace: reserve)
            Text(verbatim: subscribers).liveFont(.caption)
                .foregroundStyle(Fanous.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct SubscriptionRow: View {
    @Environment(\.l10n) private var l10n
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    let channel: SubscribedChannel
    let open: (String) -> Void
    let unsubscribe: () -> Void

    var body: some View {
        HStack(spacing: FanousScale.spacingMd) {
            NavigationLink {
                SubscribedChannelPage(channel: channel, open: open)
            } label: {
                HStack(spacing: FanousScale.spacingLg) {
                    SubscribedChannelAvatar(
                        channel: channel, size: CardMetrics.rowPicture, dot: CardMetrics.dot * 0.8, drop: 0.25)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel.displayName(l10n.language)).liveFont(.label).fontWeight(.semibold)
                            .foregroundStyle(Fanous.textPrimary).lineLimit(2)
                        if !about.isEmpty {
                            Text(about).liveFont(.caption).foregroundStyle(Fanous.textSecondary).lineLimit(2)
                        }
                        if let newest = channel.newest(l10n) {
                            Text(newest).liveFont(.caption).foregroundStyle(Fanous.textSecondary).lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.leading, FanousScale.spacingMd)
                .padding(.vertical, FanousScale.spacingMd)
                .contentShape(Rectangle())
            }
            .subscriptionLink()
            .accessibilityLabel(channel.spoken(l10n))
            .accessibilityValue([about, channel.newest(l10n) ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityIdentifier("subscription-open-\(channel.id)")
            SubscribedButton(channel: channel, compact: isNarrow, action: unsubscribe)
        }
        .padding(.trailing, FanousScale.spacingMd)
        .fanousMaterial(.card) { .rounded($0.md) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscription-\(channel.id)")
    }

    /// The handle, which keeps its own direction, and the subscribers.
    private var about: String {
        DisplayFormat.meta([channel.shownHandle.map(DisplayFormat.isolate), channel.subscribers(l10n)], l10n.language)
    }

    private var isNarrow: Bool {
        #if os(iOS)
            widthClass == .compact
        #else
            false
        #endif
    }
}

private extension View {
    /// The part of a card or row that opens the channel.
    @ViewBuilder func subscriptionLink() -> some View {
        #if os(tvOS)
            buttonStyle(TVRowButtonStyle())
        #else
            buttonStyle(.plain)
        #endif
    }
}

/// Says "Subscribed", and unsubscribes. In a narrow row it is a tick alone.
private struct SubscribedButton: View {
    @Environment(\.l10n) private var l10n
    let channel: SubscribedChannel
    let compact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if compact {
                Image(systemName: "checkmark").font(.body.weight(.semibold))
            } else {
                Label(l10n("viewer.actions.subscribed"), systemImage: "checkmark").lineLimit(1)
            }
        }
        .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
        .fixedSize()
        .accessibilityLabel(l10n("viewer.subscriptions.unsubscribeFrom", channel.displayName(l10n.language)))
        .accessibilityIdentifier("unsubscribe-\(channel.id)")
    }
}

struct SubscriptionCardPlaceholder: View {
    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            SkeletonBlock().clipShape(Circle()).frame(width: CardMetrics.picture, height: CardMetrics.picture)
            SkeletonBlock().frame(height: 18)
            SkeletonBlock(radius: \.pill).frame(height: 44)
        }
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity)
        .fanousMaterial(.card) { .rounded($0.lg) }
    }
}

struct SubscriptionRowPlaceholder: View {
    var body: some View {
        HStack(spacing: FanousScale.spacingLg) {
            SkeletonBlock().clipShape(Circle()).frame(width: CardMetrics.rowPicture, height: CardMetrics.rowPicture)
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                SkeletonBlock().frame(maxWidth: 200).frame(height: 16)
                SkeletonBlock().frame(maxWidth: 280).frame(height: 12)
            }
            Spacer(minLength: 0)
        }
        .padding(FanousScale.spacingMd)
        .fanousMaterial(.card) { .rounded($0.md) }
    }
}
