import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The queue column: tabs, live search, the offline line and the rows. Text only: no thumbnails, so nothing
/// sensitive shows before an item is opened and the list still works offline.
struct QueueColumn: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: QueueModel
    @Binding var selection: String?
    let session: AdminSession
    @State private var searchText = ""
    @State private var shownAfter: Double?
    #if os(iOS)
        @Environment(\.verticalSizeClass) private var height
    #endif
    #if os(macOS)
        /// The Mac's list has a margin of its own: with it the cards start where the buttons above them do.
        private static let cardInset = FanousScale.spacingLg - 8
        private static let searchPlacement = SearchFieldPlacement.automatic
    #else
        /// In the header, as in Studio: at the bottom of an iPhone its light text stood on the light page.
        private static let searchPlacement = SearchFieldPlacement.navigationBarDrawer(displayMode: .always)
        private static let cardInset = FanousScale.spacingLg
    #endif

    var body: some View {
        List(selection: $selection) {
            Group {
                if model.isOffline || session.isOffline { OfflineLine(lastUpdated: model.lastUpdated) }
                // The strip says only "More" for these.
                if ReviewTab.more.contains(model.tab) {
                    Text(l10n(model.tab.titleKey)).fanousFont(.label).fontWeight(.semibold)
                        .foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("queue-list-name")
                }
                if model.items.isEmpty {
                    emptyState
                } else {
                    ForEach(model.items) { item in
                        QueueRow(item: item, tab: model.tab, me: session.profile?.userID)
                            .queueCard(isPicked: item.id == selection)
                            .tag(item.id)
                            .onAppear { if shownAfter == nil { shownAfter = LaunchClock.queueShown() } }
                            .swipeActions(edge: .trailing) {
                                if model.tab == .actionNeeded {
                                    Button(l10n("admin.queue.claim")) { claim(item) }.tint(Fanous.accent)
                                }
                            }
                            .contextMenu {
                                Button(l10n("admin.queue.open")) { selection = item.id }
                                if model.tab == .actionNeeded {
                                    Button(l10n("admin.queue.claim")) { claim(item) }
                                }
                            }
                    }
                    MoreRows(model: model)
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: Self.cardInset, bottom: 6, trailing: Self.cardInset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .fanousListPage()
        // Over the list, not in it: a row asks what it contains while it updates, and the Mac app could hang there.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                #if os(iOS)
                    // An iPhone on its side has no room for it above the list.
                    if height != .compact { heading }
                #endif
                QueueTabs(tab: $model.tab)
            }
            .padding(.horizontal, FanousScale.spacingLg).padding(.vertical, FanousScale.spacingSm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { FanousSurfaceKind(kind: .page, shape: .rect) }
        }
        .navigationTitle(l10n("admin.name"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // The name is above the lists: the bar has no room for it beside four buttons.
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
            .fanousSearchField()
            .fanousHeaderBar()
        #endif
        .searchable(text: $searchText, placement: Self.searchPlacement, prompt: Text(l10n("admin.queue.search")))
        .searchSuggestions {
            ForEach(model.suggestions(for: searchText), id: \.self) { suggestion in
                Text(suggestion).searchCompletion(suggestion)
            }
        }
        .onChange(of: searchText) { _, text in model.search(text) }
        .refreshable { await model.load() }
        .task { await model.refresh() }
        .overlay(alignment: .bottom) {
            if LaunchClock.reports, let shownAfter {
                VStack {
                    Text(verbatim: "\(Int(shownAfter * 1000))").accessibilityIdentifier("queue-shown-ms")
                    Text(verbatim: "\(Int((LaunchClock.firstFrameAfter ?? -1) * 1000))")
                        .accessibilityIdentifier("first-frame-ms")
                }
                .font(.caption2).opacity(0.02)
            }
        }
    }

    #if os(iOS)
        private var heading: some View {
            HStack(spacing: FanousScale.spacingMd) {
                FanousMotif(.loader).frame(width: 28, height: 28).accessibilityHidden(true)
                Text(l10n("admin.name")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("queue-title")
            }
            // It stays in place while the list scrolls: the largest sizes would leave no room for the list.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    #endif

    @ViewBuilder private var emptyState: some View {
        if model.isLoading {
            LoadingCard()
        } else if model.failed {
            VStack(spacing: FanousScale.spacingSm) {
                Text(l10n("admin.queue.failed")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                Button(l10n("common.retry")) { Task { await model.load() } }.buttonStyle(FanousButtonStyle(.secondary))
            }
            .padding(FanousScale.spacingXl).frame(maxWidth: .infinity)
            .fanousMaterial(.card) { .rounded($0.lg) }
        } else {
            VStack(spacing: FanousScale.spacingMd) {
                Image(systemName: model.query.isEmpty ? "checkmark.seal" : "magnifyingglass").font(.system(size: 30))
                    .foregroundStyle(Fanous.accent).accessibilityHidden(true)
                Text(l10n(model.query.isEmpty ? model.tab.emptyKey : "admin.queue.noMatches"))
                    .fanousFont(.body).foregroundStyle(Fanous.textSecondary).multilineTextAlignment(.center)
                    .accessibilityIdentifier("queue-empty")
            }
            .padding(FanousScale.spacingXl).frame(maxWidth: .infinity)
            .fanousMaterial(.card) { .rounded($0.lg) }
        }
    }

    private func claim(_ item: ReviewItem) {
        Task {
            try? await session.services.review.claim(item.id)
            await model.load()
        }
    }
}

extension ReviewTab {
    var titleKey: String {
        switch self {
        case .actionNeeded: "admin.queue.actionNeeded"
        case .history: "admin.queue.history"
        case .recorded: "admin.queue.recorded"
        case .passed: "admin.queue.passed"
        }
    }

    var emptyKey: String {
        switch self {
        case .actionNeeded, .history: "admin.queue.empty"
        case .recorded: "admin.queue.recorded.empty"
        case .passed: "admin.queue.passed.empty"
        }
    }
}

/// The way to the next page, where the server has one.
struct MoreRows: View {
    @Environment(\.l10n) private var l10n
    let model: QueueModel

    var body: some View {
        if model.cursor != nil {
            Button {
                Task { await model.loadMore() }
            } label: {
                ZStack {
                    Text(l10n("admin.queue.more")).opacity(model.isLoadingMore ? 0 : 1)
                    if model.isLoadingMore { ProgressView() }
                }
            }
            .buttonStyle(FanousButtonStyle(.secondary)).disabled(model.isLoadingMore)
            .frame(maxWidth: .infinity).accessibilityIdentifier("queue-load-more")
        }
    }
}

/// "Offline, last updated 3 min ago".
struct OfflineLine: View {
    @Environment(\.l10n) private var l10n
    let lastUpdated: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Label {
                Text(text(now: context.date)).fanousFont(.label)
            } icon: {
                Image(systemName: "wifi.slash").accessibilityHidden(true)
            }
            .foregroundStyle(Fanous.textSecondary)
            .accessibilityIdentifier("offline")
        }
    }

    private func text(now: Date) -> String {
        guard let lastUpdated else { return l10n("admin.offline") }
        let minutes = max(0, Int(now.timeIntervalSince(lastUpdated) / 60))
        return DisplayFormat.counted(minutes, "admin.offline.updated", l10n)
    }
}

/// One row: title, channel and trust, reasons and the time left. Read as one VoiceOver element.
struct QueueRow: View {
    @Environment(\.l10n) private var l10n
    let item: ReviewItem
    let tab: ReviewTab
    let me: String?

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            HStack(alignment: .firstTextBaseline) {
                if item.escalate {
                    Image(systemName: "exclamationmark.shield").foregroundStyle(Fanous.errorText).accessibilityHidden(true)
                }
                Text(item.title ?? l10n("admin.item.untitled")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                    .lineLimit(3)
                Spacer(minLength: FanousScale.spacingSm)
                if tab == .actionNeeded { TimeLeft(due: item.slaDueAt) }
            }
            if let channel = item.channelName {
                Text(channelLine(channel)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
            // Said outright: a list on the Mac keeps a text to one line.
            Text(reasons).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).lineLimit(3)
            if let other = claimedBy {
                Text(l10n("admin.item.beingReviewed", other)).fanousFont(.caption).foregroundStyle(Fanous.accent)
            }
            if tab == .history, let decision = item.decision {
                Text(AdminText.decision(decision, by: item.decidedByName, l10n: l10n)).fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            if ReviewTab.more.contains(tab), let checked = item.checkedAt {
                Text(l10n("admin.queue.checked", Figures.dayAndTime(checked, l10n.language))).fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
        }
        .padding(.vertical, FanousScale.spacingXs)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("queue-row-\(item.id)")
    }

    private var claimedBy: String? {
        guard tab == .actionNeeded, let assigned = item.assignedTo, assigned != me else { return nil }
        return item.assignedToName ?? l10n("admin.item.anotherReviewer")
    }

    private func channelLine(_ channel: String) -> String {
        guard let trust = item.channelTrust else { return channel }
        return DisplayFormat.meta([channel, AdminText.optional("admin.trust.\(trust)", l10n) ?? trust], l10n.language)
    }

    private var reasons: String {
        var parts: [String] = []
        if item.minor { parts.append(l10n("admin.reason.minor")) }
        if item.nsfw || item.holdCause == .nsfw { parts.append(l10n("admin.hold.nsfw")) }
        if let cause = item.holdCause, cause != .nsfw { parts.append(l10n("admin.hold.\(cause.rawValue)")) }
        if let top = item.topCategory { parts.append(AdminText.category(top, l10n)) }
        if let risk = item.risk { parts.append(l10n("admin.item.risk", AdminText.percent(risk, l10n))) }
        return DisplayFormat.meta(parts, l10n.language)
    }
}

/// The SLA countdown. It changes once a minute, so VoiceOver never hears it more often than that.
struct TimeLeft: View {
    @Environment(\.l10n) private var l10n
    let due: Date?

    var body: some View {
        if let due {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let minutes = Int((due.timeIntervalSince(context.date) / 60).rounded(.up))
                let late = minutes <= 0
                Text(
                    late
                        ? DisplayFormat.counted(-minutes, "admin.sla.late", l10n)
                        : DisplayFormat.counted(minutes, "admin.sla.left", l10n)
                )
                .fanousFont(.caption).monospacedDigit()
                .foregroundStyle(late ? Fanous.errorText : Fanous.textSecondary)
            }
        }
    }
}

/// Small text helpers shared by the screens.
enum AdminText {
    /// The translation, or nil when the catalogue has none (server categories may be new).
    static func optional(_ key: String, _ l10n: L10n) -> String? {
        let value = l10n(key)
        return value.hasPrefix("⟦") ? nil : value
    }

    static func category(_ raw: String, _ l10n: L10n) -> String {
        optional("admin.category.\(raw)", l10n) ?? raw.replacingOccurrences(of: "_", with: " ")
    }

    static func percent(_ score: Double, _ l10n: L10n) -> String {
        DisplayFormat.percent(score, l10n.language)
    }

    static func decision(_ decision: String, by name: String?, l10n: L10n) -> String {
        let verb = optional("admin.decision.\(decision)", l10n) ?? decision
        guard let name, !name.isEmpty else { return verb }
        return l10n("admin.decision.by", verb, name)
    }

    static func timecode(_ ms: Int, _ l10n: L10n) -> String { DisplayFormat.duration(Double(ms) / 1000, l10n.language) }
}
