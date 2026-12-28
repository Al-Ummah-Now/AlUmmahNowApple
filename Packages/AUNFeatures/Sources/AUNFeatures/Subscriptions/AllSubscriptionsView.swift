import AUNCoreBridge
import AUNDesign
import SwiftUI

/// How All subscriptions shows the channels, remembered on the device.
enum SubscriptionsLayout: String, CaseIterable {
    case grid, list

    static let key = "viewer.subscriptions.view"
    var symbol: String { self == .grid ? "square.grid.2x2" : "list.bullet" }
}

/// Every channel the viewer is subscribed to, as cards or rows, with search, filters and an order. The Subscriptions page
/// and the library both open it.
struct AllSubscriptionsView: View {
    @Environment(\.viewerSubscriptions) private var services
    let open: (String) -> Void

    var body: some View {
        if let feed = services.feed { AllSubscriptionsPage(service: feed, open: open) }
    }
}

private struct AllSubscriptionsPage: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.channelLive) private var live
    @Environment(\.openViewerDestination) private var openDestination
    @Environment(\.viewerSubscriptions) private var services
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    @AppStorage(SubscriptionsLayout.key) private var layout = SubscriptionsLayout.grid
    @State private var model: AllSubscriptionsModel
    @State private var asked: SubscribedChannel?
    /// The first channel in view, so the other layout starts from it.
    @State private var top: String?
    private let changes = SubscriptionChanges.shared
    private let open: (String) -> Void

    init(service: any SubscriptionFeedServing, open: @escaping (String) -> Void) {
        _model = State(initialValue: AllSubscriptionsModel(service: service))
        self.open = open
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: max(toolSpacing, FanousScale.spacingLg)) {
                    #if os(tvOS)
                        TVPageTitle(l10n("viewer.subscriptions.all"))
                    #endif
                    tools(scroll)
                    content
                    end
                }
                .padding(.horizontal, inset)
                .padding(.vertical, FanousScale.spacingLg)
                #if os(macOS)
                    // The last channel can be scrolled clear of the notice.
                    .padding(.bottom, 72)
                #endif
            }
            .scrollPosition(id: $top, anchor: .top)
        }
        .fanousPage()
        .barTitle(l10n("viewer.subscriptions.all"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .refreshable { await model.load() }
        .task(id: model.query) { await model.ask() }
        .task(id: changes.log.count) { await model.followChanges() }
        .onChange(of: l10n.language, initial: true) { _, language in model.query.language = language }
        #if os(macOS)
            // An inset that comes and goes moves the whole Mac window's content, its sidebar too.
            .overlay(alignment: .bottom) { SubscriptionNotice(model: model) }
        #else
            .safeAreaInset(edge: .bottom) { SubscriptionNotice(model: model) }
        #endif
        .fanousAlert(
            l10n("viewer.subscriptions.unsubscribeTitle", asked?.displayName(l10n.language) ?? ""),
            isPresented: Binding {
                asked != nil
            } set: {
                if !$0 { asked = nil }
            }, presenting: asked
        ) { channel in
            Button(l10n("viewer.subscriptions.keep"), role: .cancel) {}
            Button(l10n("viewer.actions.unsubscribe"), role: .destructive) { Task { await model.unsubscribe(channel) } }
                .accessibilityIdentifier("confirm-unsubscribe")
        } message: { _ in
            Text(l10n("viewer.subscriptions.unsubscribeMessage"))
        }
    }

    private var inset: CGFloat {
        #if os(iOS)
            if widthClass == .compact { return 16 }
        #endif
        return 24
    }

    // MARK: Search, filters, order and view

    @ViewBuilder private func tools(_ scroll: ScrollViewProxy) -> some View {
        if let count = model.count, count > 0 {
            Text(DisplayFormat.counted(count, "count.channels", l10n)).liveFont(.body)
                .foregroundStyle(Fanous.textSecondary)
                .accessibilityIdentifier("subscriptions-count")
        }
        if !model.hasNone, model.phase != .failed || model.query.isNarrowed {
            let canAsk = model.counts != nil || model.phase == .loading || model.query.isNarrowed
            VStack(alignment: .leading, spacing: toolSpacing) {
                if canAsk { SubscriptionSearchField(text: $model.query.text) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FanousScale.spacingMd) {
                        if canAsk { filters }
                        Spacer(minLength: FanousScale.spacingMd)
                        if canAsk { order }
                        layoutSwitch(scroll)
                    }
                    VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                        if canAsk { ScrollView(.horizontal) { filters }.scrollIndicators(.hidden).scrollClipDisabled() }
                        HStack(spacing: FanousScale.spacingMd) {
                            if canAsk { order }
                            Spacer(minLength: 0)
                            layoutSwitch(scroll)
                        }
                    }
                }
                if let counts = model.counts, counts.new > 0 {
                    Button {
                        Task { await model.markAllSeen() }
                    } label: {
                        Label(l10n("viewer.subscriptions.markAllSeen"), systemImage: "checkmark.circle")
                    }
                    .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                    .accessibilityIdentifier("subscriptions-mark-seen")
                }
            }
            #if os(tvOS)
                .focusSection()
            #endif
        }
    }

    /// What has the remote's focus grows, and its neighbours stay clear of it.
    private var toolSpacing: CGFloat {
        #if os(tvOS)
            FanousScale.spacingXl
        #else
            FanousScale.spacingMd
        #endif
    }

    private var filters: some View {
        HStack(spacing: FanousScale.spacingSm) {
            ForEach(SubscribedChannelsQuery.Filter.allCases, id: \.self) { filter in
                SubscriptionChoice(isOn: model.query.filter == filter) {
                    model.query.filter = filter
                } label: {
                    HStack(spacing: 6) {
                        Text(l10n("viewer.subscriptions.filter.\(filter.rawValue)"))
                        if let count = count(filter), count > 0 {
                            Text(DisplayFormat.count(count, l10n.language)).monospacedDigit().opacity(0.8)
                        }
                    }
                }
                .accessibilityIdentifier("subscriptions-filter-\(filter.rawValue)")
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n("viewer.subscriptions.filter"))
    }

    private func count(_ filter: SubscribedChannelsQuery.Filter) -> Int? {
        switch filter {
        case .all: model.counts?.all
        case .new: model.counts?.new
        case .live: model.counts?.live
        }
    }

    @ViewBuilder private var order: some View {
        let title = { (sort: SubscribedChannelsQuery.Sort) in l10n("viewer.subscriptions.sort.\(sort.rawValue)") }
        #if os(tvOS)
            TVPickerRow(
                l10n("viewer.subscriptions.sort"), selection: $model.query.sort,
                options: SubscribedChannelsQuery.Sort.allCases.map { .init(title($0), $0) }
            )
            .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
            .frame(width: 640)
            .accessibilityIdentifier("subscriptions-sort")
        #else
            FanousMenu {
                ForEach(SubscribedChannelsQuery.Sort.allCases, id: \.self) { sort in
                    FanousMenuButton(title(sort), isSelected: model.query.sort == sort) { model.query.sort = sort }
                        .accessibilityIdentifier("subscriptions-sort-\(sort.rawValue)")
                }
            } label: {
                Label(title(model.query.sort), systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .buttonStyle(FanousButtonStyle(.secondary))
            .fixedSize()
            .accessibilityLabel(l10n("viewer.subscriptions.sort"))
            .accessibilityValue(title(model.query.sort))
            .accessibilityIdentifier("subscriptions-sort")
        #endif
    }

    /// One group of two. The place on the page goes over to the other layout.
    private func layoutSwitch(_ scroll: ScrollViewProxy) -> some View {
        HStack(spacing: FanousScale.spacingXs) {
            ForEach(SubscriptionsLayout.allCases, id: \.self) { choice in
                SubscriptionChoice(isOn: layout == choice) {
                    guard layout != choice else { return }
                    let place = top
                    layout = choice
                    guard let place else { return }
                    Task { @MainActor in scroll.scrollTo(place, anchor: .top) }
                } label: {
                    Image(systemName: choice.symbol).accessibilityHidden(true)
                }
                .accessibilityLabel(l10n("viewer.subscriptions.view.\(choice.rawValue)"))
                .accessibilityIdentifier("subscriptions-view-\(choice.rawValue)")
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n("viewer.subscriptions.view"))
        .accessibilityIdentifier("subscriptions-view")
    }

    // MARK: The channels

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading: placeholders
        case .failed:
            ErrorStateView { Task { await model.load() } }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("subscriptions-failed")
        case .loaded:
            if model.hasNone {
                nothing
            } else if model.isEmpty {
                noMatch
            } else {
                channels
            }
        }
    }

    @ViewBuilder private var channels: some View {
        switch layout {
        case .grid:
            grid {
                ForEach(model.channels) { channel in
                    SubscriptionCard(channel: channel, open: open) { asked = channel }
                        .task { await model.reachedEnd(channel) }
                }
            }
            .scrollTargetLayout()
        case .list:
            LazyVStack(spacing: FanousScale.spacingSm) {
                ForEach(model.channels) { channel in
                    SubscriptionRow(channel: channel, open: open) { asked = channel }
                        .task { await model.reachedEnd(channel) }
                }
            }
            .scrollTargetLayout()
        }
    }

    private func grid(@ViewBuilder _ cards: () -> some View) -> some View {
        #if os(tvOS)
            let (minimum, spacing): (CGFloat, CGFloat) = (330, 40)
        #else
            let (minimum, spacing): (CGFloat, CGFloat) = inset == 16 ? (150, 12) : (190, 16)
        #endif
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .top)], spacing: spacing, content: cards)
    }

    private var placeholders: some View {
        Group {
            switch layout {
            case .grid: grid { ForEach(0..<8, id: \.self) { _ in SubscriptionCardPlaceholder() } }
            case .list:
                VStack(spacing: FanousScale.spacingSm) { ForEach(0..<6, id: \.self) { _ in SubscriptionRowPlaceholder() } }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(l10n("viewer.subscriptions.loading"))
        .accessibilityIdentifier("subscriptions-loading")
    }

    /// Not subscribed to anything, with a way to find channels.
    private var nothing: some View {
        VStack(spacing: 0) {
            EmptyStateView(
                title: l10n("viewer.subscriptions.empty.notSubscribed"), message: l10n("viewer.library.subscriptionsEmpty"))
            if let explore = services.catalog as? any ViewerExploring, let live {
                NavigationLink {
                    ViewerExploreView(live: live, openLive: { openDestination?(.live($0)) }, service: explore, openVideo: open)
                        .barTitle(l10n("viewer.explore.title"))
                } label: {
                    Text(l10n("viewer.subscriptions.findChannels"))
                }
                .buttonStyle(FanousButtonStyle(.primary, size: .tenFoot))
                .accessibilityIdentifier("subscriptions-find")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscriptions-empty")
    }

    private var noMatch: some View {
        let searched = !model.query.text.isEmpty
        return VStack(spacing: 0) {
            EmptyStateView(title: l10n(searched ? "viewer.subscriptions.noneFound" : noneKey))
            Button(l10n(searched ? "viewer.subscriptions.clearSearch" : "viewer.subscriptions.showAll")) { model.showAll() }
                .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                .accessibilityIdentifier("subscriptions-show-all")
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscriptions-none-match")
    }

    /// Every channel of this list can also be one that is hidden on this device.
    private var noneKey: String {
        switch model.query.filter {
        case .live: "viewer.subscriptions.noneLive"
        case .new: "viewer.subscriptions.noneNew"
        case .all: "viewer.subscriptions.noneShown"
        }
    }

    @ViewBuilder private var end: some View {
        if model.phase == .loaded, model.hasMore {
            VStack(spacing: FanousScale.spacingMd) {
                if model.moreFailed {
                    Text(l10n("viewer.subscriptions.moreFailed")).liveFont(.body).foregroundStyle(Fanous.textSecondary)
                }
                if model.isLoadingMore {
                    ProgressView()
                } else {
                    Button(l10n(model.moreFailed ? "common.retry" : "viewer.search.more")) { Task { await model.loadMore() } }
                        .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                        .accessibilityIdentifier("subscriptions-more")
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// One of a few choices beside each other.
private struct SubscriptionChoice<Title: View>: View {
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Title

    var body: some View {
        Button(action: action, label: label)
            .buttonStyle(FanousButtonStyle(isOn ? .primary : .secondary, size: .tenFoot))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SubscriptionSearchField: View {
    @Environment(\.l10n) private var l10n
    @Binding var text: String

    var body: some View {
        #if os(tvOS)
            TextField(l10n("viewer.subscriptions.search"), text: $text)
                .autocorrectionDisabled()
                .frame(maxWidth: 900)
                .accessibilityIdentifier("subscriptions-search")
        #else
            HStack(spacing: FanousScale.spacingSm) {
                Image(systemName: "magnifyingglass").foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
                TextField(
                    l10n("viewer.subscriptions.search"), text: $text, prompt: fanousPrompt(l10n("viewer.subscriptions.search"))
                )
                .textFieldStyle(.plain)
                .fanousFieldAlignment()
                .fanousFieldFont(.body)
                .foregroundStyle(Fanous.textPrimary)
                .autocorrectionDisabled()
                #if os(iOS)
                    .submitLabel(.search)
                #endif
                .accessibilityIdentifier("subscriptions-search")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Fanous.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n("viewer.subscriptions.clearSearch"))
                    .accessibilityIdentifier("subscriptions-search-clear")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, text.isEmpty ? 12 : 0)
            .frame(minHeight: 44)
            .fanousMaterial(.control) { .rounded($0.md) }
        #endif
    }
}

/// What came of the last action, over the page's end: Undo after an unsubscribe, or what did not go through.
private struct SubscriptionNotice: View {
    @Environment(\.l10n) private var l10n
    #if os(tvOS)
        @FocusState private var undoFocused: Bool
    #endif
    let model: AllSubscriptionsModel

    /// Ten seconds. A UI test on a loaded machine can take longer than that to look for it.
    private static var stay: Duration {
        .seconds(UserDefaults.standard.bool(forKey: "AUNUseFixtures") ? 60 : 10)
    }

    var body: some View {
        if let undo = model.undoable {
            bar(l10n("viewer.subscriptions.unsubscribed", undo.channel.displayName(l10n.language))) {
                Button(l10n("viewer.subscriptions.undo")) { Task { await model.undo() } }
                    .buttonStyle(FanousButtonStyle(.primary, size: .tenFoot))
                    .accessibilityIdentifier("subscriptions-undo")
                    #if os(tvOS)
                        .focused($undoFocused)
                    #endif
            }
            .task(id: undo.id) {
                #if os(tvOS)
                    // Once the question has closed: the remote is far from the end of the page.
                    try? await Task.sleep(for: .milliseconds(600))
                    undoFocused = true
                #endif
                repeat {
                    do { try await Task.sleep(for: Self.stay) } catch { return }
                } while isHeld
                model.closeUndo()
            }
        } else if let failure = model.failure {
            bar(l10n(failure)) {
                Button(l10n("common.dismiss")) { model.closeFailure() }
                    .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                    .accessibilityIdentifier("subscriptions-notice-dismiss")
            }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    /// The remote is on Undo.
    private var isHeld: Bool {
        #if os(tvOS)
            undoFocused
        #else
            false
        #endif
    }

    private func bar(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: FanousScale.spacingMd) {
            Text(text).liveFont(.body).foregroundStyle(Fanous.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("subscriptions-notice")
            action()
        }
        #if os(tvOS)
            .padding(.horizontal, FanousScale.spacingXxl)
            .padding(.vertical, FanousScale.spacingXl)
        #else
            .padding(FanousScale.spacingMd)
        #endif
        // The page's own colour with an accent edge: a card's colour would be lost among the cards under it.
        .background { shape.fill(Fanous.background).shadow(color: .black.opacity(0.35), radius: 14, y: 4) }
        .overlay { shape.strokeBorder(Fanous.accent, lineWidth: 1.5) }
        .padding(FanousScale.spacingLg)
        #if os(tvOS)
            .frame(maxWidth: 1200)
            .focusSection()
        #else
            .frame(maxWidth: 560)
        #endif
    }
}
