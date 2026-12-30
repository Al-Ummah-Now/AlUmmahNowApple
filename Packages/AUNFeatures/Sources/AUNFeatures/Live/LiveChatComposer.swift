#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Under the chat: Sign in for a guest; for the signed-in viewer the field, Send, the counter near the limit, slow
    /// mode and its countdown, a subscribers-only chat's Subscribe, and why the last message was refused.
    struct LiveChatComposer: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.viewerSubscriptionSession) private var session
        @State private var gate = TermsGate()
        @FocusState private var focused: Bool
        @Bindable var writer: LiveChatWriter

        private var actions: ViewerActions { writer.actions }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                if !actions.isSignedIn {
                    Button {
                        Task {
                            if await actions.ensureSignedIn() { await writer.load() }
                        }
                    } label: {
                        Text(l10n("viewer.chat.signIn")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("chat-sign-in")
                } else if writer.needsSubscription {
                    HStack(spacing: FanousScale.spacingSm) {
                        Text(l10n("viewer.chat.subscribersOnly")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if session.canSubscribe(to: writer.channelID) {
                            Button(l10n("viewer.actions.subscribe")) { Task { await writer.subscribe() } }
                                .buttonStyle(FanousButtonStyle(.primary))
                                .accessibilityIdentifier("chat-subscribe")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("chat-subscribers-only")
                } else if writer.canPost {
                    field
                    status
                }
                if let notice = writer.notice {
                    Text(l10n(notice)).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("chat-notice")
                }
            }
            .padding(FanousScale.spacingMd)
            .termsGate(gate, actions: actions)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("chat-composer")
        }

        private var field: some View {
            HStack(alignment: .bottom, spacing: FanousScale.spacingSm) {
                ActingAvatar(actions: actions, size: 28).padding(.bottom, 6)
                TextField(l10n("viewer.chat.placeholder"), text: $writer.draft, axis: .vertical)
                    .withoutSystemFieldBox()
                    .lineLimit(1...4)
                    .fanousFieldFont(.body, severalLines: true)
                    .foregroundStyle(Fanous.textPrimary)
                    .focused($focused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .fanousMaterial(.control) { .rounded($0.md) }
                    .onSubmit { Task { await send() } }
                    .accessibilityLabel(l10n("viewer.chat.placeholder"))
                    .accessibilityIdentifier("chat-field")
                    .onChange(of: writer.draft) { _, _ in
                        if writer.notice != nil, writer.secondsLeft() == 0 { writer.notice = nil }
                    }
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: "paperplane.fill").frame(width: 20, height: 20)
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(!writer.canSend)
                .accessibilityLabel(l10n("viewer.chat.send"))
                .accessibilityIdentifier("chat-send")
            }
        }

        /// Slow mode and the countdown, ticking each second while there is one, and the counter near the limit.
        private var status: some View {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = writer.secondsLeft(at: context.date)
                HStack(spacing: FanousScale.spacingSm) {
                    if left > 0 {
                        Label(
                            l10n("viewer.chat.cooldown", DisplayFormat.number(left, l10n.language)),
                            systemImage: "timer"
                        )
                        .accessibilityIdentifier("chat-cooldown")
                    } else if writer.slowModeSeconds > 0 {
                        Label(
                            l10n("viewer.chat.slowMode", DisplayFormat.number(writer.slowModeSeconds, l10n.language)),
                            systemImage: "tortoise"
                        )
                        .accessibilityIdentifier("chat-slow-mode")
                    }
                    Spacer(minLength: 0)
                    if writer.length >= ViewerText.chatLimit - 50 {
                        Text(
                            l10n(
                                "viewer.text.counter", DisplayFormat.number(writer.length, l10n.language),
                                DisplayFormat.number(ViewerText.chatLimit, l10n.language))
                        )
                        .monospacedDigit()
                        .foregroundStyle(writer.length > ViewerText.chatLimit ? Fanous.errorText : Fanous.textSecondary)
                        .accessibilityIdentifier("chat-counter")
                    }
                }
                .fanousFont(.caption)
                .foregroundStyle(Fanous.textSecondary)
            }
        }

        private func send() async {
            guard writer.canSend, await gate.allow(actions) else { return }
            await writer.send()
        }
    }

    /// The moderators' held messages: each restored to the chat or removed.
    struct LiveChatHeldSheet: View {
        @Environment(\.l10n) private var l10n
        let writer: LiveChatWriter

        var body: some View {
            ActionSheetFrame(title: l10n("viewer.chat.held"), doneIdentifier: "chat-held-done") {
                List {
                    if writer.held.isEmpty {
                        Text(l10n("viewer.chat.heldEmpty")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("chat-held-empty")
                    }
                    ForEach(writer.held) { message in
                        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                            Text(message.authorName).fanousFont(.caption).fontWeight(.semibold)
                                .foregroundStyle(Fanous.textSecondary)
                            Text(message.text).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                            HStack(spacing: FanousScale.spacingSm) {
                                Button(l10n("viewer.chat.restore")) { Task { await writer.moderate(.restore, message) } }
                                    .buttonStyle(FanousButtonStyle(.secondary))
                                    .accessibilityIdentifier("chat-held-restore-\(message.id)")
                                Button(l10n("viewer.chat.remove")) { Task { await writer.moderate(.remove, message) } }
                                    .buttonStyle(FanousButtonStyle(.secondary))
                                    .accessibilityIdentifier("chat-held-remove-\(message.id)")
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("chat-held-\(message.id)")
                    }
                    .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                }
            }
            .task { await writer.loadHeld() }
        }
    }

    /// "Remind me" before a stream or premiere starts, with how many are waiting.
    struct LiveReminderButton: View {
        @Environment(\.l10n) private var l10n
        let writer: LiveChatWriter

        var body: some View {
            if let reminder = writer.reminder, reminder.enabled, !writer.actions.isHidden(.reminder) {
                HStack(spacing: FanousScale.spacingMd) {
                    Button {
                        Task { await writer.toggleReminder() }
                    } label: {
                        Label(
                            l10n(reminder.isSet ? "viewer.live.reminderSet" : "viewer.live.remindMe"),
                            systemImage: reminder.isSet ? "bell.fill" : "bell")
                    }
                    .buttonStyle(FanousButtonStyle(reminder.isSet ? .secondary : .primary))
                    .accessibilityAddTraits(reminder.isSet ? .isSelected : [])
                    .accessibilityIdentifier("live-reminder")
                    if reminder.count >= 1 {
                        Text(l10n("viewer.live.waiting", DisplayFormat.count(reminder.count, l10n.language)))
                            .fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("live-reminder-count")
                    }
                }
            }
        }
    }

    /// Remove for the viewer's own message; pin, unpin, remove and block for the stream's moderators.
    struct LiveChatWriterItems: View {
        @Environment(\.l10n) private var l10n
        let writer: LiveChatWriter
        let message: LiveChatMessage
        let isPinned: Bool

        var body: some View {
            if writer.canModerate {
                if isPinned {
                    Button {
                        Task { await writer.moderate(.unpin, message) }
                    } label: {
                        Label(l10n("viewer.chat.unpin"), systemImage: "pin.slash")
                    }
                    .accessibilityIdentifier("chat-unpin-\(message.id)")
                } else {
                    Button {
                        Task { await writer.moderate(.pin, message) }
                    } label: {
                        Label(l10n("viewer.chat.pin"), systemImage: "pin")
                    }
                    .accessibilityIdentifier("chat-pin-\(message.id)")
                }
            }
            // The viewer's own message has its own Remove, with the website's confirmation (LiveChatView).
            if writer.canModerate, !writer.isMine(message) {
                Button(role: .destructive) {
                    Task { await writer.moderate(.remove, message) }
                } label: {
                    Label(l10n("viewer.chat.remove"), systemImage: "trash")
                }
                .accessibilityIdentifier("chat-remove-\(message.id)")
            }
            if writer.canModerate, !writer.isMine(message), message.userID?.isEmpty == false {
                Button(role: .destructive) {
                    Task { await writer.moderate(.blockAuthor, message) }
                } label: {
                    Label(l10n("viewer.chat.blockAuthor"), systemImage: "person.crop.circle.badge.xmark")
                }
                .accessibilityIdentifier("chat-block-author-\(message.id)")
            }
        }
    }
#endif
