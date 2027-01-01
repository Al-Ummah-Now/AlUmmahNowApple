#if os(iOS) || os(macOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// A video's comments in a sheet over its watch page, opened from the Comments button beside Like and Save.
    struct CommentsSheet<Top: View>: View {
        @Environment(\.l10n) private var l10n
        @State private var model: CommentsModel
        @State private var forms = CommentForms()
        private let actions: ViewerActions
        /// Above the comments: on a Short, what its player has no room for.
        private let top: Top

        init(videoID: String, actions: ViewerActions, @ViewBuilder top: () -> Top) {
            _model = State(initialValue: CommentsModel(service: actions.videoComments(videoID), actions: actions))
            self.actions = actions
            self.top = top()
        }

        var body: some View {
            ActionSheetFrame(title: l10n("viewer.comments.title"), doneIdentifier: "comments-done", fullHeight: true) {
                ScrollView {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        top
                        CommentsSection(model: model, forms: forms)
                    }
                    .padding()
                }
                // On the page, not the whole sheet: there it took the place of the Mac's Done button's own name.
                .accessibilityIdentifier("comments-sheet")
                .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
            }
            .commentForms(forms, model: model)
        }
    }

    /// The sheets a comments page opens: the reply and edit form, a report, a block, and the guidelines.
    @MainActor @Observable
    final class CommentForms {
        let gate = TermsGate()
        fileprivate(set) var editing: CommentEditor?
        fileprivate(set) var reporting: ReportSubject?
        fileprivate(set) var blocking: ViewerComment?
    }

    extension View {
        /// Opens the sheets of the `CommentsSection` inside. Where the comments are a sheet themselves this stands around
        /// its `ActionSheetFrame`, never within: on iPhone and iPad a sheet that is opened from inside another sheet's
        /// navigation stack is built again as soon as the keyboard closes, and what was typed in it is gone.
        func commentForms(_ forms: CommentForms, model: CommentsModel) -> some View {
            modifier(CommentFormSheets(forms: forms, model: model))
        }
    }

    private struct CommentFormSheets: ViewModifier {
        @Environment(\.l10n) private var l10n
        @Bindable var forms: CommentForms
        let model: CommentsModel

        func body(content: Content) -> some View {
            content
                .termsGate(forms.gate, actions: model.actions)
                .sheet(item: $forms.editing) { editor in
                    CommentEditorSheet(editor: editor, actions: model.actions, isTooOften: { model.tooOften == .reply }) { text in
                        switch editor.mode {
                        case .reply(let parent): return await model.post(text, replyTo: parent)
                        case .edit(let comment): return await model.edit(comment, text: text)
                        }
                    }
                }
                .sheet(item: $forms.reporting) { subject in ReportSheet(subject: subject, actions: model.actions) }
                .sheet(item: $forms.blocking) { comment in
                    ViewerBlockConfirmSheet(
                        title: l10n("safety.block.userTitle", comment.author.name(l10n.language)),
                        message: l10n(ViewerBlockStore.shared.text("viewer.comments.blockMessage"))
                    ) {
                        ViewerBlockStore.shared.blockPerson(
                            id: comment.author.userID, name: comment.author.name(l10n.language))
                    }
                }
        }
    }

    /// Count and order, the composer, and the comments with their replies, as on the web. Guests read; writing asks for
    /// a sign-in and, once per account, the community guidelines.
    struct CommentsSection: View {
        @Environment(\.l10n) private var l10n
        @State private var draft = ""
        @State private var deleting: ViewerComment?
        @FocusState private var composerFocused: Bool
        let model: CommentsModel
        /// Opened by `commentForms` around the page.
        let forms: CommentForms

        private var blockStore: ViewerBlockStore { .shared }
        private var actions: ViewerActions { model.actions }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                header
                if model.isOff {
                    Text(l10n("viewer.comments.off")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(FanousScale.spacingLg)
                        .fanousMaterial(.card) { .rounded($0.lg) }
                        .accessibilityIdentifier("comments-off")
                } else if !actions.isHidden(.comments) {
                    composer
                }
                if model.heldNotice {
                    HStack(spacing: FanousScale.spacingSm) {
                        Image(systemName: "hourglass").foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
                        Text(l10n("viewer.comments.held")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("comments-held-notice")
                }
                list
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .holdsDraft(!ViewerText.trimmed(draft).isEmpty && !model.isSending)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("comments")
            .task(id: actions.identityKey) { await model.load() }
            // A live connection only while one of the viewer's own comments here waits.
            .task(id: model.isWaiting) { if model.isWaiting { await model.followReviews() } }
            .confirmationDialog(
                l10n("viewer.comments.deleteTitle"),
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible, presenting: deleting
            ) { comment in
                Button(l10n("viewer.comments.delete"), role: .destructive) {
                    Task { await model.delete(comment) }
                }
                .accessibilityIdentifier("comment-delete-confirm")
                Button(l10n("common.cancel"), role: .cancel) {}
            } message: { _ in
                Text(l10n("viewer.comments.deleteMessage"))
            }
        }

        private var header: some View {
            HStack(spacing: FanousScale.spacingSm) {
                Text(l10n("viewer.comments.title")).fanousFont(.label).fontWeight(.bold)
                    .foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if model.phase == .loaded, model.count >= 1 {
                    Text(DisplayFormat.count(model.count, l10n.language)).fanousFont(.label)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("comments-count")
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(CommentSort.allCases, id: \.self) { sort in
                        Button {
                            Task { await model.setSort(sort) }
                        } label: {
                            if model.sort == sort {
                                Label(l10n("viewer.comments.sort.\(sort.rawValue)"), systemImage: "checkmark")
                            } else {
                                Text(l10n("viewer.comments.sort.\(sort.rawValue)"))
                            }
                        }
                        .accessibilityIdentifier("comments-sort-\(sort.rawValue)")
                    }
                } label: {
                    Label(l10n("viewer.comments.sort.\(model.sort.rawValue)"), systemImage: "arrow.up.arrow.down")
                        .fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .accessibilityLabel(l10n("viewer.comments.sort"))
                .accessibilityIdentifier("comments-sort")
            }
        }

        private var composer: some View {
            VStack(alignment: .trailing, spacing: FanousScale.spacingXs) {
                HStack(alignment: .bottom, spacing: FanousScale.spacingSm) {
                    ActingAvatar(actions: actions).padding(.bottom, 6)
                    TextField(l10n("viewer.comments.placeholder"), text: $draft, axis: .vertical)
                        .lineLimit(1...6)
                        .fanousFieldFont(.body, severalLines: true)
                        .foregroundStyle(Fanous.textPrimary)
                        .focused($composerFocused)
                        .sheetFieldBox(vertical: 10)
                        .accessibilityLabel(l10n("viewer.comments.placeholder"))
                        .accessibilityIdentifier("comment-field")
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .disabled(ViewerText.trimmed(draft).isEmpty || model.isSending || isTooLong)
                    .accessibilityLabel(l10n("viewer.comments.send"))
                    .accessibilityIdentifier("comment-send")
                }
                TextCounter(text: draft, limit: ViewerText.commentLimit, identifier: "comment-counter")
                if model.tooOften == .comment { TooOftenText().padding(.bottom, FanousScale.spacingSm) }
            }
        }

        private var isTooLong: Bool { ViewerText.length(ViewerText.trimmed(draft)) > ViewerText.commentLimit }

        private func send() async {
            guard await forms.gate.allow(actions) else { return }
            if await model.post(draft) {
                draft = ""
                composerFocused = false
            }
        }

        @ViewBuilder private var list: some View {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity).padding().accessibilityIdentifier("comments-loading")
            case .failed:
                Button(l10n("common.retry")) { Task { await model.load() } }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("comments-retry")
            case .loaded:
                let shown = blockStore.filterComments(model.comments)
                if shown.isEmpty {
                    Text(l10n(model.isOff ? "viewer.comments.noneOff" : "viewer.comments.empty")).fanousFont(.body)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("comments-empty")
                } else {
                    LazyVStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        ForEach(shown) { comment in
                            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                                row(comment)
                                if comment.repliesCount > 0 { repliesBlock(comment) }
                            }
                        }
                        if model.next != nil {
                            Button(l10n("viewer.comments.more")) { Task { await model.loadMore() } }
                                .buttonStyle(FanousButtonStyle(.secondary))
                                .accessibilityIdentifier("comments-more")
                        }
                    }
                }
            }
        }

        @ViewBuilder private func repliesBlock(_ comment: ViewerComment) -> some View {
            let open = model.expanded.contains(comment.id)
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Button {
                    Task { await model.toggleReplies(comment) }
                } label: {
                    Label(
                        open ? l10n("viewer.comments.hideReplies") : DisplayFormat.replies(comment.repliesCount, l10n),
                        systemImage: open ? "chevron.up" : "chevron.down"
                    )
                    .fanousFont(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.link)
                    .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("comment-replies-\(comment.id)")
                if open {
                    ForEach(blockStore.filterComments(model.replies[comment.id] ?? [])) { reply in row(reply) }
                    if model.repliesNext[comment.id] != nil {
                        Button(l10n("viewer.comments.moreReplies")) { Task { await model.loadMoreReplies(comment) } }
                            .fanousFont(.caption)
                            .foregroundStyle(Fanous.link)
                            .accessibilityIdentifier("comment-more-replies-\(comment.id)")
                    }
                }
            }
            .padding(.leading, 48)
        }

        private func row(_ comment: ViewerComment) -> some View {
            CommentRow(
                comment: comment, ownPhoto: actions.authorPhoto,
                isMine: comment.isWritten(by: actions.currentUserID, channelID: actions.currentChannelID),
                canWrite: !model.isOff && !actions.isHidden(.comments),
                like: { Task { await model.toggleLike(comment) } },
                reply: {
                    Task {
                        guard await forms.gate.allow(actions) else { return }
                        model.startReply()
                        forms.editing = CommentEditor(mode: .reply(comment.replyTo.flatMap(parent) ?? comment))
                    }
                },
                edit: { forms.editing = CommentEditor(mode: .edit(comment)) },
                delete: { deleting = comment },
                report: {
                    Task {
                        guard await actions.ensureSignedIn() else { return }
                        forms.reporting = ReportSubject(target: .comment, id: comment.id)
                    }
                },
                block: { forms.blocking = comment })
        }

        /// Replies answer the top-level comment, as on the web: a reply to a reply goes under the same comment.
        private func parent(_ id: String) -> ViewerComment? { model.comments.first { $0.id == id } }
    }

    /// One comment: who, when, the text, Like, Reply, and the menu with Edit and Delete for one's own, Report and Block
    /// for the rest.
    struct CommentRow: View {
        @Environment(\.l10n) private var l10n
        let comment: ViewerComment
        let ownPhoto: URL?
        let isMine: Bool
        let canWrite: Bool
        let like: () -> Void
        let reply: () -> Void
        let edit: () -> Void
        let delete: () -> Void
        let report: () -> Void
        let block: () -> Void

        private var name: String { comment.author.name(l10n.language) }

        var body: some View {
            HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                AvatarView(
                    name: name, url: (isMine ? ownPhoto : nil) ?? comment.author.avatarURL,
                    size: comment.replyTo == nil ? 36 : 28, ring: false
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(name).fanousFont(.caption).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                            .lineLimit(1)
                        if let role = comment.authorRole { CommentRoleBadge(role: role) }
                        if let date = comment.createdAt {
                            Text(DisplayFormat.published(date, to: Date(), l10n.language)).fanousFont(.caption)
                                .foregroundStyle(Fanous.textSecondary)
                                .lineLimit(1)
                        }
                        if comment.isEdited {
                            Text(l10n("viewer.comments.edited")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        }
                    }
                    if comment.isPinned {
                        Label(l10n("viewer.comments.pinned"), systemImage: "pin").fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                    }
                    Text(comment.text).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("comment-text-\(comment.id)")
                    if comment.isHeld {
                        Text(l10n("viewer.comments.heldBadge")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("comment-held-\(comment.id)")
                    }
                    if comment.isEditHeld {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n("viewer.comments.editHeldBadge")).fanousFont(.caption).fontWeight(.semibold)
                            Text(l10n("viewer.comments.editHeld")).fanousFont(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("comment-edit-held-\(comment.id)")
                    }
                    HStack(spacing: FanousScale.spacingLg) {
                        Button(action: like) {
                            Label {
                                Text(comment.likesCount > 0 ? DisplayFormat.count(comment.likesCount, l10n.language) : "")
                            } icon: {
                                Image(systemName: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            }
                            .frame(minWidth: 44, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel(l10n("viewer.actions.like"))
                        .accessibilityValue(DisplayFormat.count(comment.likesCount, l10n.language))
                        .accessibilityAddTraits(comment.isLiked ? .isSelected : [])
                        .accessibilityIdentifier("comment-like-\(comment.id)")
                        if canWrite {
                            Button(l10n("viewer.comments.reply"), action: reply)
                                .frame(minHeight: 32)
                                .accessibilityIdentifier("comment-reply-\(comment.id)")
                        }
                        Spacer(minLength: 0)
                        menu
                    }
                    .fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
                    .buttonStyle(.plain)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("comment-\(comment.id)")
        }

        private var menu: some View {
            Menu {
                if isMine {
                    Button(action: edit) { Label(l10n("viewer.comments.edit"), systemImage: "pencil") }
                        .accessibilityIdentifier("comment-edit-\(comment.id)")
                    Button(role: .destructive, action: delete) {
                        Label(l10n("viewer.comments.delete"), systemImage: "trash")
                    }
                    .accessibilityIdentifier("comment-delete-\(comment.id)")
                } else {
                    Button(action: report) { Label(l10n("viewer.report.comment"), systemImage: "flag") }
                        .accessibilityIdentifier("comment-report-\(comment.id)")
                    if comment.author.userID?.isEmpty == false {
                        Button(action: block) {
                            Label(l10n("viewer.comments.block"), systemImage: "hand.raised.slash")
                        }
                        .accessibilityIdentifier("comment-block-\(comment.id)")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
                    .accessibilityLabel(l10n("safety.moreActionsFor", name))
            }
            .menuIndicator(.hidden)
            .accessibilityIdentifier("comment-menu-\(comment.id)")
        }
    }

    /// What the editor sheet writes: a reply under a comment, or a new text for one's own.
    struct CommentEditor: Identifiable {
        enum Mode {
            case reply(ViewerComment)
            case edit(ViewerComment)
        }
        let id = UUID()
        let mode: Mode
    }

    struct CommentEditorSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var text: String
        @State private var sending = false
        @FocusState private var focused: Bool
        let editor: CommentEditor
        let actions: ViewerActions
        /// Read in `body`, so the sheet follows it.
        let isTooOften: () -> Bool
        let send: (String) async -> Bool

        init(
            editor: CommentEditor, actions: ViewerActions, isTooOften: @escaping () -> Bool,
            send: @escaping (String) async -> Bool
        ) {
            self.editor = editor
            self.actions = actions
            self.isTooOften = isTooOften
            self.send = send
            if case .edit(let comment) = editor.mode {
                _text = State(initialValue: comment.text)
            } else {
                _text = State(initialValue: "")
            }
        }

        private var title: String {
            switch editor.mode {
            case .reply(let parent): l10n("viewer.comments.replyTo", parent.author.name(l10n.language))
            case .edit: l10n("viewer.comments.editTitle")
            }
        }

        /// What the box held when it opened.
        private var original: String {
            if case .edit(let comment) = editor.mode { return comment.text }
            return ""
        }

        private var canSend: Bool {
            let clean = ViewerText.trimmed(text)
            return !clean.isEmpty && ViewerText.length(clean) <= ViewerText.commentLimit && !sending
        }

        var body: some View {
            SheetStack {
                // A long comment scrolls behind the bar.
                ScrollView {
                    VStack(alignment: .trailing, spacing: FanousScale.spacingSm) {
                        HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                            ActingAvatar(actions: actions).padding(.top, 6)
                            TextField(l10n("viewer.comments.replyPlaceholder"), text: $text, axis: .vertical)
                                .lineLimit(3...12)
                                .fanousFieldFont(.body, severalLines: true)
                                .foregroundStyle(Fanous.textPrimary)
                                .focused($focused)
                                .sheetFieldBox()
                                .accessibilityLabel(title)
                                .accessibilityIdentifier("comment-editor-field")
                        }
                        TextCounter(text: text, limit: ViewerText.commentLimit, identifier: "comment-editor-counter")
                        if !isEdit, isTooOften() { TooOftenText() }
                    }
                    .padding(FanousScale.spacingLg)
                }
                .scrollBounceBehavior(.basedOnSize)
                .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
                .fanousPage()
                .fanousPageSheetTitle(title)
                .sheetActions(cancelIdentifier: "comment-editor-cancel", hasDraft: text != original, isSending: sending) {
                    Button(l10n(isEdit ? "viewer.comments.save" : "viewer.comments.send")) {
                        Task {
                            sending = true
                            if await send(text) { dismiss() }
                            sending = false
                        }
                    }
                    .disabled(!canSend)
                    .accessibilityIdentifier("comment-editor-send")
                }
            }
            .onAppear { focused = true }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
            #else
                .frame(minWidth: 440, minHeight: 300)
            #endif
        }

        private var isEdit: Bool {
            if case .edit = editor.mode { return true }
            return false
        }
    }

    /// "9,620 / 10,000" near and over the limit, in the error colour when over; nothing before.
    struct TextCounter: View {
        @Environment(\.l10n) private var l10n
        let text: String
        let limit: Int
        let identifier: String

        var body: some View {
            let length = ViewerText.length(ViewerText.trimmed(text))
            if length >= limit * 9 / 10 {
                Text(
                    l10n(
                        "viewer.text.counter", DisplayFormat.number(length, l10n.language),
                        DisplayFormat.number(limit, l10n.language))
                )
                .fanousFont(.caption)
                .monospacedDigit()
                .foregroundStyle(length > limit ? Fanous.errorText : Fanous.textSecondary)
                .accessibilityIdentifier(identifier)
            }
        }
    }
#endif
