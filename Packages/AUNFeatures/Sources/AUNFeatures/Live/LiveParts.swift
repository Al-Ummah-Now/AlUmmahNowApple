import AUNCoreBridge
import AUNDesign
import SwiftUI

private extension View {
    func liveFont(_ role: FanousTextRole, tvRole: FanousTextRole = .tvBody) -> some View {
        #if os(tvOS)
            fanousFont(tvRole)
        #else
            fanousFont(role)
        #endif
    }
}

/// A small label beside a title or on a card: Live, Premiere, an event tag.
struct LiveTag: View {
    let text: String
    var isLive = false

    var body: some View {
        Text(text)
            .liveFont(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(isLive ? Fanous.part(\.badgeLiveText) : Fanous.part(\.buttonSecondaryText))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background { if isLive { FanousShape.capsule.fill(Fanous.part(\.badgeLiveBg)) } }
            .overlay { if !isLive { FanousShape.capsule.strokeBorder(Fanous.outline, lineWidth: 1) } }
    }
}

/// What a stream is beside its status. Nothing for a plain live stream.
struct LiveTags: View {
    @Environment(\.l10n) private var l10n
    let kind: LiveKind
    let event: LiveEventType?
    var isLive = false

    var body: some View {
        // One row, or one under the other when large text makes them wider than the card
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { tags }
            VStack(alignment: .leading, spacing: 6) { tags }
        }
    }

    @ViewBuilder private var tags: some View {
        Group {
            if isLive { LiveTag(text: l10n("live.now"), isLive: true).accessibilityIdentifier("live-tag-now") }
            if kind == .premiere { LiveTag(text: l10n("live.premiere")).accessibilityIdentifier("live-tag-premiere") }
            if let event { LiveTag(text: l10n("live.event.\(event.rawValue)")).accessibilityIdentifier("live-tag-event") }
        }
    }
}

/// A stream in a list: as a video's card, with what it is and when.
struct LiveCardContent: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let stream: LiveStream

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailImage(url: stream.thumbnailURL)
            VStack(alignment: .leading, spacing: 5) {
                Text(stream.title)
                    .liveFont(.label).fontWeight(.semibold)
                    .foregroundStyle(Fanous.part(\.cardVideoTitle))
                    #if !os(tvOS)
                        .lineLimit(2)
                    #endif
                    .multilineTextAlignment(.leading)
                if hasTags { LiveTags(kind: stream.kind, event: stream.eventType, isLive: stream.status == .live) }
                Text(DisplayFormat.meta([stream.channelName, when], l10n.language))
                    .liveFont(.caption)
                    .foregroundStyle(Fanous.part(\.cardVideoMeta))
                    #if !os(tvOS)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    #endif
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasTags: Bool { stream.status == .live || stream.kind == .premiere || stream.eventType != nil }

    private var when: String? {
        if stream.status == .live { return stream.viewers.map { l10n("live.watching", DisplayFormat.number($0, l10n.language)) } }
        return stream.scheduledStart.map { DisplayFormat.dateTime($0, l10n.language) }
    }
}

/// The live rail of home: on air first, then coming.
struct LiveRail: View {
    @Environment(\.l10n) private var l10n
    let streams: [LiveStream]
    var cardWidth: CGFloat = 260
    let open: (LiveStream) -> Void
    let seeAll: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            HStack {
                Text(l10n("live.title")).fanousFont(.title).fontWeight(.bold).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let seeAll {
                    Button(l10n("live.seeAll"), action: seeAll).buttonStyle(.plain).fanousFont(.label)
                        .foregroundStyle(Fanous.link).accessibilityIdentifier("live-see-all")
                }
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: FanousScale.spacingLg) {
                    ForEach(streams) { stream in
                        Button {
                            open(stream)
                        } label: {
                            LiveCardContent(stream: stream).frame(width: cardWidth)
                        }
                        .buttonStyle(VideoCardButtonStyle())
                        .accessibilityIdentifier("live-card-\(stream.id)")
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rail-live")
    }
}

/// The messages beside a stream, or as they were beside its recording. With a `writer` (iPhone, iPad and Mac) the
/// signed-in viewer writes, removes their own messages and reports in the app, and the stream's moderators pin,
/// remove, restore and block.
struct LiveChatView: View {
    @Environment(\.l10n) private var l10n
    @State private var blockingMessage: LiveChatMessage?
    @State private var reportingMessage: LiveChatMessage?
    @State private var showingHeld = false
    #if os(tvOS)
        @FocusState private var focusedMessage: String?
    #endif
    let streamID: String
    let webBaseURL: URL
    let messages: [LiveChatMessage]
    let pinned: LiveChatMessage?
    let isReplay: Bool
    let onReportMessage: ((LiveChatMessage) -> Void)?
    /// Removes the viewer's own message (not in a replay), as on the website.
    let onRemoveOwnMessage: ((LiveChatMessage) -> Void)?
    @State private var removingMessage: LiveChatMessage?
    let writer: LiveChatWriter?

    init(
        streamID: String = "", webBaseURL: URL,
        messages: [LiveChatMessage], pinned: LiveChatMessage?, isReplay: Bool,
        onReportMessage: ((LiveChatMessage) -> Void)? = nil, onRemoveOwnMessage: ((LiveChatMessage) -> Void)? = nil,
        writer: LiveChatWriter? = nil
    ) {
        self.writer = writer
        self.streamID = streamID
        self.webBaseURL = webBaseURL
        self.messages = messages
        self.pinned = pinned
        self.isReplay = isReplay
        self.onReportMessage = onReportMessage
        self.onRemoveOwnMessage = onRemoveOwnMessage
    }

    private var blockStore: ViewerBlockStore { .shared }
    /// The remote is on a message: a new one does not take the list away from it.
    private var isReading: Bool {
        #if os(tvOS)
            focusedMessage != nil
        #else
            false
        #endif
    }
    private var visibleMessages: [LiveChatMessage] {
        blockStore.filterMessages(isReplay ? messages : writer?.merged(messages) ?? messages)
    }
    private var visiblePinned: LiveChatMessage? {
        let shown = isReplay ? pinned : writer.map { $0.pinned(pinned) } ?? pinned
        return shown.flatMap { blockStore.isChatUserBlocked(id: $0.userID, name: $0.authorName) ? nil : $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(l10n(isReplay ? "live.chat.replay" : "live.chat")).liveFont(.label).fontWeight(.bold)
                    .foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("live-chat-title")
                Spacer(minLength: 0)
                #if os(iOS) || os(macOS)
                    if let writer, writer.canModerate, !isReplay {
                        Button {
                            showingHeld = true
                        } label: {
                            Image(systemName: "tray")
                                .foregroundStyle(Fanous.textSecondary)
                                .frame(width: 44, height: 32)
                                .contentShape(Rectangle())
                                .accessibilityLabel(l10n("viewer.chat.held"))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("chat-held")
                    }
                #endif
            }
            .padding(FanousScale.spacingMd)
            #if os(tvOS)
                if onReportMessage != nil, !visibleMessages.isEmpty || visiblePinned != nil {
                    Text(l10n("safety.report.tvChatHint")).fanousFont(.tvBody)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Fanous.textSecondary)
                        .padding([.horizontal, .bottom], FanousScale.spacingMd)
                        .accessibilityIdentifier("tv-report-chat-hint")
                }
            #endif
            Rectangle().fill(Fanous.divider).frame(height: 1)
            if let visiblePinned {
                HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                    Image(systemName: "pin").foregroundStyle(Fanous.textSecondary).accessibilityLabel(l10n("live.chat.pinned"))
                    line(visiblePinned)
                }
                .padding(FanousScale.spacingMd)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fanousMaterial(.control) { _ in .rect }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live-chat-pinned")
            }
            if visibleMessages.isEmpty {
                Text(l10n(isReplay ? "live.chat.replayEmpty" : "live.chat.empty")).liveFont(.body)
                    .foregroundStyle(Fanous.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal)
                    .accessibilityIdentifier("live-chat-empty")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                            ForEach(visibleMessages) { line($0).id($0.id) }
                        }
                        .padding(FanousScale.spacingMd)
                    }
                    .defaultScrollAnchor(isReplay ? .top : .bottom)
                    .onChange(of: visibleMessages.last?.id) { _, last in
                        if let last, !isReading { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
                .frame(minHeight: 160)
            }
            #if os(iOS) || os(macOS)
                if let writer, !isReplay, !writer.isHidden, !writer.actions.isHidden(.chat) {
                    Rectangle().fill(Fanous.divider).frame(height: 1)
                    LiveChatComposer(writer: writer)
                }
            #endif
        }
        // Fills the room it is given, so it is the same card with and without messages
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-chat")
        #if os(iOS) || os(macOS)
            .alert(
                l10n("live.chat.removeOwnTitle"),
                isPresented: Binding(get: { removingMessage != nil }, set: { if !$0 { removingMessage = nil } }),
                presenting: removingMessage
            ) { message in
                Button(l10n("live.chat.remove"), role: .destructive) { onRemoveOwnMessage?(message) }
                .accessibilityIdentifier("remove-own-chat-confirm")
                Button(l10n("common.cancel"), role: .cancel) {}
            } message: { _ in
                Text(l10n("live.chat.removeOwnBody"))
            }
            .sheet(
                isPresented: Binding(
                    get: { blockingMessage != nil },
                    set: { if !$0 { blockingMessage = nil } }
                )
            ) {
                if let msg = blockingMessage {
                    ViewerBlockConfirmSheet(
                        title: l10n("safety.block.userTitle", msg.authorName),
                        message: l10n("safety.block.userMessage")
                    ) {
                        blockStore.blockChatUser(id: msg.userID, name: msg.authorName)
                    }
                }
            }
            .sheet(item: $reportingMessage) { message in
                if let actions = writer?.actions {
                    ReportSheet(subject: ReportSubject(target: .liveChat, id: message.id), actions: actions)
                }
            }
            .sheet(isPresented: $showingHeld) {
                if let writer { LiveChatHeldSheet(writer: writer) }
            }
            .onChange(of: pinned?.id) { _, _ in writer?.pinnedChanged() }
        #endif
    }

    private func line(_ message: LiveChatMessage) -> some View {
        Group {
            #if os(tvOS)
                if let onReportMessage {
                    Button {
                        onReportMessage(message)
                    } label: {
                        messageBody(message)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TVRowButtonStyle())
                    .focused($focusedMessage, equals: message.id)
                    .accessibilityHint(l10n("safety.report.message"))
                    .accessibilityIdentifier("tv-report-chat-\(message.id)")
                } else {
                    messageBody(message)
                }
            #else
                let userID = message.userID?.trimmingCharacters(in: .whitespacesAndNewlines)
                let hasUserID = userID?.isEmpty == false
                // The viewer's own message: Remove, never Report or Block (the website's rule)
                let isOwn = ViewerOwnershipStore.shared.ownership.wrote(userID: userID) || writer?.isMine(message) == true
                let canRemove = isOwn && !isReplay && onRemoveOwnMessage != nil
                let moderates = !isReplay && writer?.canModerate == true
                HStack(alignment: .top, spacing: FanousScale.spacingXs) {
                    messageBody(message)
                    if canRemove || !isOwn || moderates {
                        Menu {
                            if let writer, !isReplay {
                                LiveChatWriterItems(writer: writer, message: message, isPinned: visiblePinned?.id == message.id)
                            }
                            if canRemove {
                                Button(role: .destructive) {
                                    removingMessage = message
                                } label: {
                                    Label(l10n("live.chat.remove"), systemImage: "trash")
                                }
                                .accessibilityIdentifier("remove-own-chat-\(message.id)")
                            }
                            if !isOwn { reportAndBlock(message, hasUserID: hasUserID) }
                        } label: {
                            moreLabel(message)
                        }
                        .menuIndicator(.hidden)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("chat-actions-\(message.id)")
                    }
                }
            #endif
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-chat-message-\(message.id)")
    }

    #if !os(tvOS)
        /// Report (in the app when signed in, else the website's form) and Block: never on the viewer's own message.
        @ViewBuilder private func reportAndBlock(_ message: LiveChatMessage, hasUserID: Bool) -> some View {
            if let actions = writer?.actions, actions.isSignedIn, !actions.isHidden(.report) {
                Button {
                    reportingMessage = message
                } label: {
                    Label(l10n("safety.report.message"), systemImage: "flag")
                }
                .accessibilityIdentifier("report-chat-\(message.id)")
            } else {
                Link(
                    destination: ViewerReportURL.liveChat(
                        streamID: streamID, messageID: message.id, language: l10n.language.rawValue,
                        webBaseURL: webBaseURL)
                ) {
                    Label(l10n("safety.report.message"), systemImage: "flag")
                }
                .accessibilityIdentifier("report-chat-\(message.id)")
            }
            if hasUserID {
                Button {
                    blockingMessage = message
                } label: {
                    Label(l10n("safety.block.user"), systemImage: "hand.raised.slash")
                }
                .accessibilityIdentifier("block-chat-user-\(message.id)")
            }
        }

        private func moreLabel(_ message: LiveChatMessage) -> some View {
            Image(systemName: "ellipsis")
                .font(.caption)
                .foregroundStyle(Fanous.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(l10n("safety.moreActionsFor", message.authorName))
        }
    #endif

    @ViewBuilder private func messageMetadata<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(tvOS)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6, content: content)
                VStack(alignment: .leading, spacing: 4, content: content)
            }
        #else
            HStack(spacing: 6, content: content)
        #endif
    }

    private func messageBody(_ message: LiveChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            messageMetadata {
                if isReplay {
                    Text(DisplayFormat.duration(Double(message.offsetMs) / 1000, l10n.language)).monospacedDigit()
                        .foregroundStyle(Fanous.textSecondary)
                }
                Text(message.authorName).fontWeight(.semibold).foregroundStyle(Fanous.textSecondary)
                if let role = message.authorRole { LiveTag(text: l10n("live.chat.role.\(role.rawValue)")) }
            }
            .liveFont(.caption)
            Text(message.text).liveFont(.body).foregroundStyle(Fanous.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// In place of the player: what is coming, over, or cancelled.
struct LiveNotice: View {
    @Environment(\.l10n) private var l10n
    let content: LiveContent
    let untilStart: Double?

    private var isPremiere: Bool { content.timed.state.kind == .premiere }
    private var start: Date? { content.timed.state.scheduledStart ?? content.stream.scheduledStart }

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            switch content.mode {
            case .soon:
                countdown
                Text(l10n(isPremiere ? "live.premiere.together" : "live.soon.body")).liveFont(.body)
                    .foregroundStyle(Fanous.textSecondary)
                if let start {
                    Text(l10n("live.scheduledFor", DisplayFormat.dateTime(start, l10n.language))).liveFont(.body)
                        .foregroundStyle(Fanous.textSecondary)
                }
            case .cancelled: headline(l10n(isPremiere ? "live.premiere.cancelled" : "live.cancelled"))
            default:
                headline(l10n(isPremiere ? "live.premiere.ended" : "live.ended"))
                if !isPremiere { Text(l10n("live.recordingPreparing")).liveFont(.body).foregroundStyle(Fanous.textSecondary) }
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, minHeight: 200)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-notice")
    }

    @ViewBuilder private var countdown: some View {
        if !isPremiere {
            headline(l10n("live.soon"))
        } else if let untilStart, untilStart > 0 {
            if untilStart >= 86_400 {
                let days = Int(untilStart / 86_400)
                headline(
                    l10n(
                        "live.premiere.inDays.\(DisplayFormat.pluralCategory(days, l10n.language))",
                        DisplayFormat.number(days, l10n.language)))
            } else {
                Text(l10n("live.premiere.in")).liveFont(.body).foregroundStyle(Fanous.textSecondary)
                Text(DisplayFormat.duration(untilStart.rounded(.up), l10n.language))
                    .liveFont(.title, tvRole: .tvHero).fontWeight(.bold).monospacedDigit()
                    .foregroundStyle(Fanous.textPrimary)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("live-countdown")
            }
        } else {
            headline(l10n("live.premiere.starting"))
        }
    }

    private func headline(_ text: String) -> some View {
        Text(text).liveFont(.headline, tvRole: .tvHero).foregroundStyle(Fanous.textPrimary)
    }
}

/// Title, tags, and how many are watching.
struct LiveDetails: View {
    @Environment(\.l10n) private var l10n
    @State private var confirmBlockChannel = false
    let content: LiveContent
    let viewers: Int?
    let webBaseURL: URL

    private var blockStore: ViewerBlockStore { .shared }
    private var channelName: String? { content.stream.channelName }
    private var channelID: String? {
        let trimmed = content.stream.channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
    private var blockLabel: String? {
        if let channelName, !channelName.isEmpty { return channelName }
        return channelID != nil ? l10n("safety.blockedList.kind.channel") : nil
    }
    private var isBlocked: Bool {
        blockStore.isChannelBlocked(id: content.stream.channelID, name: channelName)
    }
    /// A channel the signed-in account manages: its own stream, so no Report or Block (the website's rule).
    private var isOwn: Bool { ViewerOwnershipStore.shared.ownership.ownsChannel(content.stream.channelID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if content.mode == .live || content.timed.state.kind == .premiere || content.timed.state.eventType != nil {
                LiveTags(
                    kind: content.timed.state.kind, event: content.timed.state.eventType, isLive: content.mode == .live)
            }
            HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(content.stream.title).liveFont(.title, tvRole: .tvHero).fontWeight(.bold).foregroundStyle(
                        Fanous.textPrimary
                    )
                    .accessibilityIdentifier("live-title")
                    let meta = DisplayFormat.meta([content.stream.channelName, watching], l10n.language)
                    if !meta.isEmpty {
                        Text(meta).liveFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("live-metadata")
                    }
                }
                Spacer(minLength: 0)
                #if os(iOS) || os(macOS)
                    if !isOwn {
                        Menu {
                            Link(
                                destination: ViewerReportURL.liveStream(
                                    id: content.stream.id, language: l10n.language.rawValue, webBaseURL: webBaseURL)
                            ) {
                                Label(l10n("safety.report.stream"), systemImage: "flag")
                            }
                            .accessibilityIdentifier("report-live-stream")
                            if let channelID {
                                Link(
                                    destination: ViewerReportURL.channel(
                                        id: channelID, language: l10n.language.rawValue, webBaseURL: webBaseURL)
                                ) {
                                    Label(l10n("safety.report.channel"), systemImage: "flag")
                                }
                                .accessibilityIdentifier("report-live-channel")
                            }
                            if blockLabel != nil, !isBlocked {
                                Button {
                                    confirmBlockChannel = true
                                } label: {
                                    Label(l10n("safety.block.channel"), systemImage: "hand.raised.slash")
                                }
                                .accessibilityIdentifier("block-live-channel")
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
                        .accessibilityIdentifier("live-actions-menu")
                    }
                #endif
            }
            if let description = content.stream.description, !description.isEmpty {
                Text(description).liveFont(.body).foregroundStyle(Fanous.textPrimary)
                    .accessibilityIdentifier("live-description")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(iOS) || os(macOS)
            .sheet(isPresented: $confirmBlockChannel) {
                if let label = blockLabel {
                    ViewerBlockConfirmSheet(
                        title: l10n("safety.block.channelTitle", label),
                        message: l10n("safety.block.channelMessage")
                    ) {
                        blockStore.blockChannel(id: content.stream.channelID, name: channelName ?? "")
                    }
                }
            }
        #endif
    }

    private var watching: String? {
        content.mode == .live ? viewers.map { l10n("live.watching", DisplayFormat.number($0, l10n.language)) } : nil
    }
}

extension LiveContent {
    var hasChat: Bool {
        switch mode {
        case .live, .soon: timed.state.chat.enabled
        case .recording: timed.state.chat.replay
        case .ended, .cancelled: false
        }
    }
}
