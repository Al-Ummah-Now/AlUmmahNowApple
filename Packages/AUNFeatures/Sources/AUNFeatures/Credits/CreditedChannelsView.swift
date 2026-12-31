import AUNCoreBridge
import AUNDesign
import SwiftUI

/// One channel of the list: its picture, name and subscribers, and its own Subscribe.
private struct CreditedChannelRow: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.viewerSubscriptionSession) private var session
    let model: CreditedChannelsModel
    let channel: CreditedChannel
    let canFollow: Bool
    let open: ((CreditedChannel) -> Void)?

    #if os(tvOS)
        private static let picture: CGFloat = 80
    #else
        private static let picture: CGFloat = 44
    #endif

    private var isPlain: Bool { model.namesOnly || channel.id.isEmpty }
    private var isOwn: Bool { ViewerOwnershipStore.shared.ownership.ownsChannel(channel.id) }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    identity
                    action
                }
            } else {
                HStack(spacing: FanousScale.spacingMd) {
                    // No Spacer: beside one the name is offered only a part of the free width, and is cut
                    identity.frame(maxWidth: .infinity, alignment: .leading)
                    action
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("credited-channel-\(channel.id)")
    }

    @ViewBuilder private var identity: some View {
        #if os(tvOS)
            label
        #else
            if let open, !isPlain {
                Button {
                    open(channel)
                } label: {
                    label.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("credited-open-\(channel.id)")
            } else {
                label
            }
        #endif
    }

    private var label: some View {
        HStack(spacing: FanousScale.spacingMd) {
            ChannelAvatar(url: channel.avatarURL, name: channel.name, size: Self.picture).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name).liveFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !isPlain, let count = channel.subscribers {
                    Text(DisplayFormat.subscribers(count, l10n)).liveFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var action: some View {
        if isPlain || ViewerBlockStore.shared.isChannelBlocked(id: channel.id, name: channel.name) {
            EmptyView()
        } else if isOwn {
            Text(l10n("collab.yourChannel")).liveFont(.caption).foregroundStyle(Fanous.textSecondary).fixedSize()
                .accessibilityIdentifier("credited-own-\(channel.id)")
        } else if canFollow, session.canSubscribe(to: channel.id) {
            let subscribed = channel.isSubscribed == true
            Button {
                Task { await model.toggle(channel.id, signIn: session.requestSignIn) }
            } label: {
                Text(l10n(subscribed ? "viewer.actions.subscribed" : "viewer.actions.subscribe")).lineLimit(1)
            }
            .buttonStyle(FanousButtonStyle(subscribed ? .secondary : .primary, size: .tenFoot))
            .fixedSize()
            .disabled(model.busy.contains(channel.id))
            .accessibilityLabel(
                l10n(subscribed ? "collab.subscribedTo" : "collab.subscribeTo", DisplayFormat.isolate(channel.name))
            )
            .accessibilityAddTraits(subscribed ? .isSelected : [])
            .accessibilityIdentifier("credited-subscribe-\(channel.id)")
        }
    }
}

/// The rows of the list, with a line between them.
private struct CreditedChannelRows: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: CreditedChannelsModel
    let canFollow: Bool
    let open: ((CreditedChannel) -> Void)?

    #if os(tvOS)
        private static let gap: CGFloat = 20
    #else
        private static let gap: CGFloat = 10
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.channels) { channel in
                if channel.id != model.channels.first?.id {
                    Rectangle().fill(Fanous.divider).frame(height: 1)
                }
                CreditedChannelRow(model: model, channel: channel, canFollow: canFollow, open: open)
                    .padding(.vertical, Self.gap)
            }
        }
        .fanousAlert(
            l10n("viewer.channel.subscriptionError"),
            isPresented: Binding(get: { model.failure == .failed }, set: { if !$0 { model.failure = nil } })
        ) {
            Button(l10n("common.cancel"), role: .cancel) {}
        }
        .fanousAlert(
            l10n("viewer.channel.subscriptionSignIn"),
            isPresented: Binding(get: { model.failure == .signIn }, set: { if !$0 { model.failure = nil } })
        ) {
            Button(l10n("common.cancel"), role: .cancel) {}
        }
    }
}

#if os(iOS) || os(macOS)
    /// "Channels in this video": every channel with its own Subscribe. The system's bottom sheet on iPhone, its card on
    /// iPad, a window sheet with Done on Mac.
    struct CreditedChannelsSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        let model: CreditedChannelsModel
        let canFollow: Bool
        /// Called once the sheet has closed itself.
        let open: ((CreditedChannel) -> Void)?

        private var rows: some View {
            CreditedChannelRows(
                model: model, canFollow: canFollow,
                open: open.map { open in
                    { channel in
                        dismiss()
                        open(channel)
                    }
                })
        }

        var body: some View {
            #if os(macOS)
                MacActionSheet(title: l10n("collab.sheetTitle")) {
                    rows.padding(.horizontal, FanousScale.spacingLg)
                } footer: {
                    MacSheetDone(l10n("common.done"), id: "credited-done") { dismiss() }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("credited-sheet")
            #else
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: FanousScale.spacingMd) {
                        Text(l10n("collab.sheetTitle")).fanousFont(.label).fontWeight(.semibold)
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Fanous.textPrimary)
                                .frame(width: 44, height: 44)
                                .fanousMaterial(.control, .circle)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(l10n("common.dismiss"))
                        .accessibilityIdentifier("credited-done")
                    }
                    .padding(.horizontal, FanousScale.spacingLg)
                    .padding(.top, FanousScale.spacingXl)
                    .padding(.bottom, FanousScale.spacingSm)
                    ScrollView {
                        rows.padding(.horizontal, FanousScale.spacingLg).padding(.bottom, FanousScale.spacingLg)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("credited-sheet")
            #endif
        }
    }

    /// Holds the channels of an item and the list they open, for the row inside `content`. A page that lays the row out
    /// one way or another puts this around both: the list stays open, and what was read stays, when the layout changes.
    struct CreditedChannelsHost<Content: View>: View {
        @Environment(\.fanous) private var theme
        @Environment(\.sheetTheme) private var sheetTheme
        @Environment(\.viewerSubscriptionSession) private var session
        @Environment(\.openViewerDestination) private var openDestination
        @State private var model: CreditedChannelsModel
        private let canFollow: Bool
        private let content: Content

        init(
            channels: [CreditedChannel], item: CreditedItem, namesOnly: Bool, service: (any ViewerCollectionsServing)?,
            canFollow: Bool = true, @ViewBuilder content: () -> Content
        ) {
            _model = State(
                initialValue: CreditedChannelsModel(channels: channels, item: item, namesOnly: namesOnly, service: service))
            self.canFollow = canFollow && service != nil
            self.content = content()
        }

        var body: some View {
            content
                .environment(model)
                .task(id: session.generation) { await model.reload() }
                .sheet(isPresented: Bindable(model).isListOpen) {
                    CreditedChannelsSheet(
                        model: model, canFollow: canFollow,
                        open: openDestination.map { destination in { destination(.channel($0.id)) } }
                    )
                    .environment(\.fanous, sheetTheme ?? theme)
                }
        }
    }

    /// The row with its own host, where nothing above it changes the layout.
    struct CreditedChannelsRow: View {
        let channels: [CreditedChannel]
        let item: CreditedItem
        let namesOnly: Bool
        let service: (any ViewerCollectionsServing)?
        var canFollow = true

        var body: some View {
            CreditedChannelsHost(
                channels: channels, item: item, namesOnly: namesOnly, service: service, canFollow: canFollow
            ) {
                CreditedChannelsLine(canFollow: canFollow && service != nil)
            }
        }
    }

    /// The channel row of an item that credits other channels: their pictures, the owner's name with "and B" or "and 3
    /// more" under it, and one Subscribe. Both open the list, where each channel has its own.
    struct CreditedChannelsLine: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(CreditedChannelsModel.self) private var model
        @Environment(\.keepsCreditNamesWhole) private var keepsNamesWhole
        let canFollow: Bool

        private var others: Int { model.channels.count - 1 }

        var body: some View {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    stacked
                } else {
                    // One row while the owner's name keeps a readable width beside the button
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: FanousScale.spacingMd) {
                            names.frame(
                                minWidth: 0, idealWidth: keepsNamesWhole ? nil : 190, maxWidth: .infinity, alignment: .leading)
                            subscribe
                        }
                        stacked
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("watch-credit")
        }

        private var stacked: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                names
                subscribe
            }
        }

        private var names: some View {
            Button {
                model.isListOpen = true
            } label: {
                HStack(spacing: 10) {
                    ChannelStack(channels: model.channels, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.channels.first?.name ?? "").fanousFont(.label).fontWeight(.semibold)
                            .foregroundStyle(Fanous.textPrimary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        Group {
                            if others == 1, let second = model.channels.last {
                                SteadyFit {
                                    ViewThatFits(in: .horizontal) {
                                        Text(CreditText.second(second.name, l10n)).lineLimit(1)
                                        Text(CreditText.more(1, l10n))
                                    }
                                }
                            } else {
                                Text(CreditText.more(others, l10n))
                            }
                        }
                        .fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                    }
                    .multilineTextAlignment(.leading)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(CreditText.line(model.channels.map(\.name), l10n))
            .accessibilityHint(l10n("collab.openChannels"))
            .accessibilityIdentifier("watch-credit-open")
        }

        @ViewBuilder private var subscribe: some View {
            if canFollow, !model.namesOnly {
                let all = model.followsAll { ViewerOwnershipStore.shared.ownership.ownsChannel($0.id) }
                Button {
                    model.isListOpen = true
                } label: {
                    HStack(spacing: 6) {
                        if all { Image(systemName: "bell") }
                        Text(l10n(all ? "viewer.actions.subscribed" : "viewer.actions.subscribe")).lineLimit(1)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                }
                .buttonStyle(FanousButtonStyle(all ? .secondary : .primary))
                .fixedSize()
                .accessibilityLabel(l10n(all ? "viewer.actions.subscribed" : "viewer.actions.subscribe"))
                .accessibilityHint(l10n("collab.openChannels"))
                .accessibilityIdentifier("watch-credit-subscribe")
            }
        }
    }
#endif

#if os(tvOS)
    /// The credit as a button the remote reaches, and the list it opens at the reading side's far edge.
    struct TVCreditButton: View {
        @Environment(\.l10n) private var l10n
        let model: CreditedChannelsModel
        @Binding var showing: Bool

        var body: some View {
            Button {
                showing = true
            } label: {
                HStack(spacing: 16) {
                    ChannelStack(channels: model.channels, size: 48)
                    ChannelNames(channels: model.channels)
                    Image(systemName: l10n.language.isRTL ? "chevron.left" : "chevron.right").imageScale(.small)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(FanousButtonStyle(.secondary, textRole: .tvBody))
            .accessibilityHint(l10n("collab.openChannels"))
            .accessibilityIdentifier("watch-credit-open")
        }
    }

    /// The credit of a page that is not all player: its button and list together.
    struct TVCreditRow: View {
        @State private var model: CreditedChannelsModel
        @State private var showing = false

        init(
            channels: [CreditedChannel], item: CreditedItem, namesOnly: Bool, service: (any ViewerCollectionsServing)?
        ) {
            _model = State(
                initialValue: CreditedChannelsModel(channels: channels, item: item, namesOnly: namesOnly, service: service))
        }

        var body: some View {
            TVCreditButton(model: model, showing: $showing)
                .fullScreenCover(isPresented: $showing) {
                    TVCreditedChannelsPanel(model: model).presentationBackground(.clear)
                }
        }
    }

    struct TVCreditedChannelsPanel: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @Environment(\.viewerSubscriptionSession) private var session
        let model: CreditedChannelsModel
        /// False leaves nothing to focus: made for kids, or only names.
        private var hasActions: Bool { !model.namesOnly }

        var body: some View {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 32) {
                    Text(l10n("collab.sheetTitle")).font(.title3.weight(.bold)).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    ScrollView {
                        CreditedChannelRows(model: model, canFollow: true, open: nil)
                            // Room for the ring of the button in focus
                            .padding(.horizontal, 24)
                    }
                    .padding(.horizontal, -24)
                    .focusSection()
                    // On the line alone: on the panel, false takes the focus from every button in it
                    Text(l10n("collab.tv.back")).font(.callout).foregroundStyle(Fanous.textSecondary)
                        .focusable(!hasActions)
                }
                .padding(60)
                .frame(width: 860)
                .frame(maxHeight: .infinity, alignment: .top)
                .background { FanousSurfaceKind(kind: .page, shape: .rect).ignoresSafeArea() }
            }
            .ignoresSafeArea()
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            .onExitCommand { dismiss() }
            .task(id: session.generation) { await model.reload() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("credited-sheet")
        }
    }
#endif

extension EnvironmentValues {
    /// Where a wider layout can take the row's place: the row then asks for the room its names need.
    @Entry var keepsCreditNamesWhole = false
}
