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

    var body: some View {
        List(selection: $selection) {
            Section {
                QueueTabs(tab: $model.tab)
                if model.isOffline || session.isOffline { OfflineLine(lastUpdated: model.lastUpdated) }
            }
            Section {
                if model.items.isEmpty {
                    emptyState
                } else {
                    ForEach(model.items) { item in
                        QueueRow(item: item, tab: model.tab, me: session.profile?.userID)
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
            } header: {
                // The strip says only "More" for these.
                if ReviewTab.more.contains(model.tab) {
                    Text(l10n(model.tab.titleKey)).fanousSectionText().accessibilityIdentifier("queue-list-name")
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(l10n("admin.name"))
        .searchable(text: $searchText, prompt: Text(l10n("admin.queue.search")))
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

    @ViewBuilder private var emptyState: some View {
        if model.isLoading {
            ProgressView().frame(maxWidth: .infinity)
        } else if model.failed {
            VStack(spacing: FanousScale.spacingSm) {
                Text(l10n("admin.queue.failed")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                Button(l10n("common.retry")) { Task { await model.load() } }.buttonStyle(FanousButtonStyle(.secondary))
            }
            .frame(maxWidth: .infinity)
        } else {
            Text(l10n(model.query.isEmpty ? model.tab.emptyKey : "admin.queue.noMatches"))
                .fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                .accessibilityIdentifier("queue-empty")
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

/// The lists in one row. Where the four do not fit, those that need nobody are behind "More".
private struct QueueTabs: View {
    @Environment(\.l10n) private var l10n
    @Binding var tab: ReviewTab

    var body: some View {
        #if os(macOS)
            // One layout: in a ViewThatFits the app stood still for good when another list was chosen.
            withMore
        #else
            ViewThatFits(in: .horizontal) {
                segments(ReviewTab.main + ReviewTab.more).fixedSize()
                withMore
            }
        #endif
    }

    private var withMore: some View {
        HStack(spacing: FanousScale.spacingSm) {
            segments(ReviewTab.main)
            more
        }
    }

    private func segments(_ tabs: [ReviewTab]) -> some View {
        #if os(macOS)
            // Made anew in another language: its accessibility is never set while the row updates.
            QueueSegments(name: l10n("admin.queue.tabs"), titles: tabs.map { l10n($0.titleKey) }, tabs: tabs, tab: $tab)
                .id(l10n.language)
        #else
            Picker(l10n("admin.queue.tabs"), selection: $tab) {
                ForEach(tabs, id: \.self) { Text(l10n($0.titleKey)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("queue-tabs")
        #endif
    }

    private var more: some View {
        let isChosen = ReviewTab.more.contains(tab)
        return Menu {
            ForEach(ReviewTab.more, id: \.self) { option in
                Button {
                    tab = option
                } label: {
                    if tab == option {
                        Label(l10n(option.titleKey), systemImage: "checkmark")
                    } else {
                        Text(l10n(option.titleKey))
                    }
                }
                .accessibilityAddTraits(tab == option ? .isSelected : [])
                .accessibilityIdentifier("queue-list-\(option.rawValue)")
            }
        } label: {
            HStack(spacing: 4) {
                Text(l10n("admin.more"))
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            }
            .fanousFont(.label).fontWeight(isChosen ? .semibold : .regular)
            .foregroundStyle(isChosen ? AnyShapeStyle(Fanous.accent) : AnyShapeStyle(Fanous.textPrimary))
            .frame(minHeight: 32).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityValue(isChosen ? l10n(tab.titleKey) : "")
        .accessibilityIdentifier("queue-more-lists")
    }
}

#if os(macOS)
    /// The tabs as the system draws them. SwiftUI's own segmented picker sets its accessibility on every update; in a
    /// list row that asks the row what it contains while the row is updating, and the app could hang there.
    private struct QueueSegments: NSViewRepresentable {
        let name: String
        let titles: [String]
        let tabs: [ReviewTab]
        @Binding var tab: ReviewTab

        @MainActor
        final class Coordinator: NSObject {
            var choose: (Int) -> Void = { _ in }
            var shown: Int?
            var hasChanged = false

            @objc func changed(_ sender: NSSegmentedControl) { choose(sender.selectedSegment) }
        }

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> NSSegmentedControl {
            let control = NSSegmentedControl(
                labels: titles, trackingMode: .selectOne, target: context.coordinator,
                action: #selector(Coordinator.changed))
            control.segmentDistribution = .fillEqually
            for segment in titles.indices { control.setAlignment(.center, forSegment: segment) }
            control.setAccessibilityLabel(name)
            control.setAccessibilityIdentifier("queue-tabs")
            return control
        }

        func updateNSView(_ control: NSSegmentedControl, context: Context) {
            context.coordinator.choose = { index in
                if tabs.indices.contains(index) { tab = tabs[index] }
            }
            // None where the chosen list is behind "More".
            let chosen = tabs.firstIndex(of: tab) ?? -1
            if let shown = context.coordinator.shown, shown != chosen { context.coordinator.hasChanged = true }
            context.coordinator.shown = chosen
            if control.selectedSegment != chosen { control.selectedSegment = chosen }
        }

        /// As wide as SwiftUI's picker: tight around its words at first, equal parts once another list was chosen.
        func sizeThatFits(_ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context: Context) -> CGSize? {
            context.coordinator.hasChanged ? control.intrinsicContentSize : control.fittingSize
        }
    }
#endif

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
