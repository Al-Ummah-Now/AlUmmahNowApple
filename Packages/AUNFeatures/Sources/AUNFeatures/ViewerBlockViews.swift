import AUNDesign
import SwiftUI

/// Accessible in-app confirmation for blocking a channel or chat user (never a system alert).
struct ViewerBlockConfirmSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var cancelFocused: Bool
    @AccessibilityFocusState private var cancelSpoken: Bool
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15
    @State private var contentHeight: CGFloat = 240

    let title: String
    let message: String
    let onConfirm: () -> Void

    var body: some View {
        Group {
            #if os(macOS)
                page.fanousSheetHeight()
            #else
                ScrollView { page }
            #endif
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
            cancelFocused = true
            cancelSpoken = true
        }
        #if !os(macOS)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(iOS)
            .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(contentHeight)])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #elseif os(macOS)
            .frame(width: 460)
        #endif
    }

    private var page: some View {
        VStack(spacing: FanousScale.spacingLg) {
            Image(systemName: "hand.raised.slash")
                .font(.title)
                .foregroundStyle(Fanous.errorText)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: titleSize, weight: .bold))
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .font(.system(size: bodySize))
                .foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits {
                HStack(spacing: FanousScale.spacingMd) { buttons }
                VStack(spacing: FanousScale.spacingMd) { buttons }
            }
        }
        .multilineTextAlignment(.center)
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        #if os(iOS)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { height in
                if height > 0 { contentHeight = ceil(height) }
            }
        #endif
    }

    /// Large text fills the button's own height: its marks and tails stay clear of the edge.
    private var labelInsets: EdgeInsets {
        dynamicTypeSize.isAccessibilitySize
            ? EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6) : EdgeInsets()
    }

    @ViewBuilder private var buttons: some View {
        let cancel = Button {
            dismiss()
        } label: {
            Text(l10n("common.cancel"))
                .font(.system(size: labelSize, weight: .semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(labelInsets)
        }
        .buttonStyle(FanousButtonStyle(.primary))
        .focused($cancelFocused)
        .accessibilityFocused($cancelSpoken)
        .accessibilityIdentifier("block-confirm-cancel")
        #if !os(tvOS)
            cancel.keyboardShortcut(.cancelAction)
        #else
            cancel
        #endif
        Button(role: .destructive) {
            onConfirm()
            dismiss()
        } label: {
            Text(l10n("safety.block.confirm"))
                .font(.system(size: labelSize, weight: .semibold))
                .foregroundStyle(Fanous.errorText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(labelInsets)
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .accessibilityIdentifier("block-confirm-action")
    }
}

/// Full-width blocked-channel placeholder with wrapped message and Unblock action (scales with Dynamic Type).
struct BlockedChannelCard: View {
    @Environment(\.l10n) private var l10n
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15

    let channelDisplayName: String
    let cardIdentifier: String
    let unblockIdentifier: String
    let onUnblock: () -> Void

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            Image(systemName: "hand.raised.slash")
                .font(.title2)
                .foregroundStyle(Fanous.textSecondary)
                .accessibilityHidden(true)
            Text(l10n(ViewerBlockStore.shared.text("safety.blocked.channelBanner"), channelDisplayName))
                .font(.system(size: bodySize))
                .foregroundStyle(Fanous.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onUnblock()
            } label: {
                Text(l10n("safety.unblock"))
                    .font(.system(size: labelSize, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier(unblockIdentifier)
        }
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 640, minHeight: 220)
        .frame(maxWidth: .infinity)
        .fanousMaterial(.hero) { .rounded($0.lg) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(cardIdentifier)
    }
}

#if os(iOS) || os(macOS)
    /// The blocked channels and people, each with a way to unblock.
    struct BlockedListSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
        @ScaledMetric(relativeTo: .caption) private var captionSize: CGFloat = 13
        @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15
        let store: ViewerBlockStore

        var body: some View {
            SheetStack {
                Group {
                    if store.entries.isEmpty {
                        EmptyStateView(
                            title: l10n("safety.blockedList.emptyTitle"),
                            message: l10n(ViewerBlockStore.shared.text("safety.blockedList.emptyMessage"))
                        )
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("blocked-list-empty")
                    } else {
                        List {
                            ForEach(store.entries) { entry in
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: FanousScale.spacingMd) {
                                        entryLabels(entry)
                                        Spacer(minLength: 0)
                                        unblockButton(entry)
                                    }
                                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                                        entryLabels(entry)
                                        unblockButton(entry)
                                    }
                                }
                                .padding(.vertical, 4)
                                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                            }
                        }
                        .scrollContentBackground(.hidden)
                    }
                }
                #if os(macOS)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fanousPage()
                    .macSheetTitle(l10n("safety.blockedList.title"))
                    .macSheetDone(l10n("common.dismiss"), id: "blocked-list-done") { dismiss() }
                #else
                    .fanousPage()
                    .navigationTitle(l10n("safety.blockedList.title"))
                    .fanousHeaderBar()
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            Text(l10n("safety.blockedList.title"))
                            .fanousFont(.headline)
                            .foregroundStyle(Fanous.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        }
                        ToolbarItem(placement: .cancellationAction) {
                            Button(l10n("common.dismiss")) { dismiss() }
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityIdentifier("blocked-list-done")
                        }
                    }
                #endif
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(macOS)
                .frame(minWidth: 420, minHeight: 360)
            #endif
        }

        private func displayName(for entry: BlockedEntry) -> String {
            let trimmed = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            return l10n(Self.kindKey(entry.kind))
        }

        static func kindKey(_ kind: BlockedEntry.Kind) -> String {
            switch kind {
            case .channel: "safety.blockedList.kind.channel"
            case .chatUser: "safety.blockedList.kind.user"
            case .person: "safety.blockedList.kind.person"
            }
        }

        private func entryLabels(_ entry: BlockedEntry) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(for: entry))
                    .font(.system(size: bodySize, weight: .medium))
                    .foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(l10n(Self.kindKey(entry.kind)))
                    .font(.system(size: captionSize))
                    .foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func unblockButton(_ entry: BlockedEntry) -> some View {
            Button {
                store.unblock(id: entry.id)
            } label: {
                Text(l10n("safety.unblock"))
                    .font(.system(size: labelSize, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Fanous.accent)
            .frame(minHeight: 44)
            .accessibilityLabel(l10n("safety.unblockFor", displayName(for: entry)))
            .accessibilityIdentifier("unblock-\(entry.id)")
        }
    }
#endif

#if os(tvOS)
    /// The blocked channels and people on Apple TV; choosing one unblocks it.
    struct TVBlockedList: View {
        @Environment(\.l10n) private var l10n
        let store: ViewerBlockStore

        var body: some View {
            List {
                TVPageTitle(l10n("safety.blockedList.title"))
                if store.entries.isEmpty {
                    EmptyStateView(
                        title: l10n("safety.blockedList.emptyTitle"),
                        message: l10n(ViewerBlockStore.shared.text("safety.blockedList.emptyMessage"))
                    )
                    .focusable()
                    .accessibilityIdentifier("blocked-list-empty")
                }
                Section {
                    ForEach(store.entries) { entry in
                        let name = entry.name.isEmpty ? l10n("safety.blockedList.kind.channel") : entry.name
                        Button {
                            store.unblock(id: entry.id)
                        } label: {
                            HStack(spacing: 24) {
                                Text(name).foregroundStyle(Fanous.textPrimary)
                                Spacer()
                                Text(l10n("safety.unblock")).foregroundStyle(Fanous.textSecondary)
                            }
                        }
                        .accessibilityLabel(l10n("safety.unblockFor", name))
                        .accessibilityIdentifier("unblock-\(entry.id)")
                    }
                }
                .fanousRows()
            }
            .fanousListPage()
        }
    }
#endif
