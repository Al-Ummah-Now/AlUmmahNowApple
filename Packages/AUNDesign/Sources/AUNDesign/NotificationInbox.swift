#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import SwiftUI

    /// Header notification bell: what is new since the inbox was last opened, capped at `9+` / `٩+` like the web's
    /// `unreadBadge` (`Core#40`). Opening the inbox marks the shown notifications seen, which clears it.
    public struct NotificationBellButton: View {
        @Environment(\.l10n) private var l10n
        let unseenCount: Int
        let action: () -> Void

        public init(unseenCount: Int, action: @escaping () -> Void) {
            self.unseenCount = unseenCount
            self.action = action
        }

        private var badgeText: String? { DisplayFormat.badgeCap9(unseenCount, l10n.language) }

        public var body: some View {
            Button(action: action) {
                HStack(spacing: 2) {
                    Image(systemName: "bell")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Fanous.part(\.navIcon))
                        .padding(.vertical, 4)
                    if let badge = badgeText {
                        Text(badge)
                            .fanousFont(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(Fanous.onBadge)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Fanous.badge))
                            .accessibilityIdentifier("notifications-badge")
                    }
                }
            }
            .accessibilityLabel(l10n("notifications.title"))
            .accessibilityValue(badgeText ?? "")
            .accessibilityIdentifier("notifications-bell")
        }
    }

    /// Notification inbox & quiet-hours sheet (`Core#40` + `E22-D6`).
    public struct NotificationsSheetView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        let service: any NotificationsServicing
        let quietHoursEnabled: Bool
        let localPrayerWindows: [PrayerQuietWindow]
        let onOpenItem: ((OpenedNotification.Item) -> Void)?
        let onBadgeUpdate: (NotificationBadge) -> Void

        @State private var items: [NotificationEntry] = []
        @State private var quietHours = NotificationQuietHours()
        @State private var loaded = false
        @State private var loadFailed = false
        @State private var quietHoursLoaded = false
        /// Nil until it is read, and where the server has no such setting.
        @State private var collaborationNotices: Bool?

        public init(
            service: any NotificationsServicing,
            quietHoursEnabled: Bool = false,
            localPrayerWindows: [PrayerQuietWindow] = [],
            onOpenItem: ((OpenedNotification.Item) -> Void)? = nil,
            onBadgeUpdate: @escaping (NotificationBadge) -> Void
        ) {
            self.onOpenItem = onOpenItem
            self.service = service
            self.quietHoursEnabled = quietHoursEnabled
            self.localPrayerWindows = localPrayerWindows
            self.onBadgeUpdate = onBadgeUpdate
        }

        public static func localizedTitle(for item: NotificationEntry, l10n: L10n) -> String {
            if let formatted = formattedMessage(for: item, l10n: l10n) {
                return formatted
            }
            let titleKey = "notifications.item.\(item.notificationKey)"
            let resolved = l10n(titleKey)
            if resolved != titleKey { return resolved }
            return item.title.isEmpty ? l10n("notifications.item.default") : item.title
        }

        private struct FormattedParams {
            var video: String
            var stream: String
            var channel: String
            var tier: String
            var inviter: String
            var member: String
            var owner: String
            var actor: String
            var reason: String
            var handle: String
            var post: String
            var ownerChannel: String

            init(item: NotificationEntry, language: AppLanguage) {
                func param(_ key: String) -> String {
                    (item.params[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let isAr = language == .ar
                func localizedParam(_ base: String) -> String {
                    if isAr {
                        let arVal = param("\(base)_ar")
                        if !arVal.isEmpty { return arVal }
                    }
                    return param(base)
                }
                func iso(_ text: String) -> String {
                    text.isEmpty ? "" : DisplayFormat.isolate(text)
                }
                video = iso(localizedParam("videoTitle"))
                let rawStream = localizedParam("streamTitle")
                stream = rawStream.isEmpty ? video : iso(rawStream)
                let rawChannel = localizedParam("channelName")
                channel = iso(rawChannel.isEmpty ? localizedParam("channel") : rawChannel)
                let tierRaw = isAr ? param("tier_ar") : param("tier_en")
                tier = iso(tierRaw.isEmpty ? param("tier") : tierRaw)
                inviter = iso(localizedParam("inviter"))
                member = iso(localizedParam("member"))
                owner = iso(localizedParam("owner"))
                actor = iso(localizedParam("actorName"))
                reason = iso(param("reason"))
                handle = iso(param("handle"))
                post = iso(param("postExcerpt"))
                ownerChannel = iso(localizedParam("ownerChannel"))
            }
        }

        private static func formattedMessage(for item: NotificationEntry, l10n: L10n) -> String? {
            let p = FormattedParams(item: item, language: l10n.language)
            return formattedMediaMessage(key: item.notificationKey, p: p, l10n: l10n)
                ?? formattedChannelOrTierMessage(key: item.notificationKey, p: p, l10n: l10n)
                ?? formattedCollaborationMessage(key: item.notificationKey, p: p, l10n: l10n)
        }

        private static func formattedCollaborationMessage(key: String, p: FormattedParams, l10n: L10n) -> String? {
            guard key.hasPrefix("collaboration"), !p.channel.isEmpty, !p.video.isEmpty else { return nil }
            let message = "notifications.item.\(key).msg"
            switch key {
            case "collaborationInvited" where !p.ownerChannel.isEmpty, "collaborationRemoved" where !p.ownerChannel.isEmpty:
                return l10n(message, p.ownerChannel, p.channel, p.video)
            case "collaborationFileReplaced" where !p.ownerChannel.isEmpty,
                "collaborationAudienceChanged" where !p.ownerChannel.isEmpty:
                return l10n(message, p.ownerChannel, p.video, p.channel)
            case "collaborationAccepted", "collaborationDeclined", "collaborationWithdrawn", "collaborationCancelledByTeam":
                return l10n(message, p.channel, p.video)
            case "collaborationRemovedByTeam" where !p.reason.isEmpty:
                return l10n(message, p.channel, p.video, p.reason)
            case "collaborationTakenDown":
                return l10n(message, p.video, p.channel)
            default: return nil
            }
        }

        private static func formattedMediaMessage(key: String, p: FormattedParams, l10n: L10n) -> String? {
            switch key {
            case "newVideo" where !p.channel.isEmpty && !p.video.isEmpty:
                l10n("notifications.item.newVideo.msg", p.channel, p.video)
            case "newPost" where !p.channel.isEmpty && !p.post.isEmpty:
                l10n("notifications.item.newPost.msg", p.channel, p.post)
            case "liveStarted" where !p.channel.isEmpty && !p.stream.isEmpty:
                l10n("notifications.item.liveStarted.msg", p.channel, p.stream)
            case "liveSoon" where !p.channel.isEmpty && !p.stream.isEmpty:
                l10n("notifications.item.liveSoon.msg", p.channel, p.stream)
            case "premiereCancelled" where !p.stream.isEmpty:
                l10n("notifications.item.premiereCancelled.msg", p.stream)
            case "commentReply" where !p.actor.isEmpty:
                l10n("notifications.item.commentReply.msg", p.actor)
            case "newComment" where !p.video.isEmpty:
                l10n("notifications.item.newComment.msg", p.video)
            case "postCommentHeld" where !p.channel.isEmpty:
                l10n("notifications.item.postCommentHeld.msg", p.channel)
            case "videoCommentHeld" where !p.video.isEmpty:
                l10n("notifications.item.videoCommentHeld.msg", p.video)
            case "commentEditHeld" where !p.channel.isEmpty:
                l10n("notifications.item.commentEditHeld.msg", p.channel)
            case "newSubscriber" where !p.channel.isEmpty:
                l10n("notifications.item.newSubscriber.msg", p.channel)
            case "uploadReady" where !p.video.isEmpty:
                l10n("notifications.item.uploadReady.msg", p.video)
            case "uploadFailed" where !p.video.isEmpty:
                l10n("notifications.item.uploadFailed.msg", p.video)
            case "reviewApproved" where !p.video.isEmpty:
                l10n("notifications.item.reviewApproved.msg", p.video)
            case "reviewRejected" where !p.video.isEmpty:
                l10n("notifications.item.reviewRejected.msg", p.video)
            case "reviewNeeded" where !p.video.isEmpty:
                l10n("notifications.item.reviewNeeded.msg", p.video)
            default:
                nil
            }
        }

        private static func formattedChannelOrTierMessage(key: String, p: FormattedParams, l10n: L10n) -> String? {
            switch key {
            case "channelInviteReceived" where !p.inviter.isEmpty && !p.channel.isEmpty:
                l10n("notifications.item.channelInviteReceived.msg", p.inviter, p.channel)
            case "channelInviteAccepted" where !p.member.isEmpty && !p.channel.isEmpty:
                l10n("notifications.item.channelInviteAccepted.msg", p.member, p.channel)
            case "tierRequestApproved" where !p.tier.isEmpty:
                l10n("notifications.item.tierRequestApproved.msg", p.tier)
            case "tierRequestDeclined" where !p.tier.isEmpty:
                l10n("notifications.item.tierRequestDeclined.msg", p.tier)
            case "tierRequestReceived" where !p.tier.isEmpty:
                l10n("notifications.item.tierRequestReceived.msg", p.tier)
            case "channelMovedIn" where !p.channel.isEmpty:
                l10n("notifications.item.channelMovedIn.msg", p.channel)
            case "channelMovedOutByTeam" where !p.channel.isEmpty:
                l10n("notifications.item.channelMovedOutByTeam.msg", p.channel)
            case "channelMovedOutByTeamWithReason" where !p.channel.isEmpty && !p.reason.isEmpty:
                l10n("notifications.item.channelMovedOutByTeamWithReason.msg", p.channel, p.reason)
            case "channelHandleChangedByTeam" where !p.channel.isEmpty && !p.handle.isEmpty:
                l10n("notifications.item.channelHandleChangedByTeam.msg", p.channel, p.handle)
            case "channelDesignResetByTeam" where !p.channel.isEmpty && !p.reason.isEmpty:
                l10n("notifications.item.channelDesignResetByTeam.msg", p.channel, p.reason)
            case "channelMoveOffered" where !p.owner.isEmpty && !p.channel.isEmpty:
                l10n("notifications.item.channelMoveOffered.msg", p.owner, p.channel)
            case "channelMoveAccepted" where !p.member.isEmpty && !p.channel.isEmpty:
                l10n("notifications.item.channelMoveAccepted.msg", p.member, p.channel)
            case "channelMoveDeclined" where !p.member.isEmpty && !p.channel.isEmpty:
                l10n("notifications.item.channelMoveDeclined.msg", p.member, p.channel)
            case "channelMoveCancelled" where !p.channel.isEmpty:
                l10n("notifications.item.channelMoveCancelled.msg", p.channel)
            case "channelMoveStopped" where !p.channel.isEmpty:
                l10n("notifications.item.channelMoveStopped.msg", p.channel)
            default:
                nil
            }
        }

        public var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        inboxSection
                        if quietHoursEnabled && quietHoursLoaded {
                            quietHoursSection
                        }
                        CollaborationNoticesCard(isOn: $collaborationNotices, service: service)
                    }
                    .padding(FanousScale.spacingLg)
                    .tint(Fanous.link)
                }
                .fanousPage()
                .navigationTitle(l10n("notifications.title"))
                // A sheet's large title never showed on the dark header; the header draws it, as Search's filters.
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .fanousHeaderBar(title: l10n("notifications.title"))
                #if os(macOS)
                    .safeAreaInset(edge: .bottom, spacing: 0) { NotificationsDoneBar() }
                #else
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(l10n("common.done")) { dismiss() }
                            .accessibilityIdentifier("notifications-done")
                        }
                    }
                #endif
            }
            .task { await load() }
        }

        private var inboxSection: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                // Only while something is unread, as on the web.
                if items.contains(where: { !$0.isRead }) {
                    HStack {
                        Spacer()
                        Button(l10n("notifications.markAllRead")) {
                            Task {
                                if let badge = try? await service.markAllRead() {
                                    onBadgeUpdate(badge)
                                    for index in items.indices { items[index].isRead = true }
                                }
                            }
                        }
                        .fanousFont(.caption)
                        .foregroundStyle(Fanous.link)
                        .accessibilityIdentifier("notifications-mark-all-read")
                    }
                }

                if !loaded {
                    ThemeLoader()
                        .frame(maxWidth: .infinity)
                        .padding(FanousScale.spacingLg)
                } else if loadFailed {
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        Text(l10n("common.error.load"))
                            .fanousFont(.body)
                            .foregroundStyle(Fanous.errorText)
                        Button(l10n("common.retry")) {
                            Task { await load() }
                        }
                        .fanousFont(.label)
                        .foregroundStyle(Fanous.link)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(FanousScale.spacingLg)
                    .fanousMaterial(.card) { .rounded($0.lg) }
                } else if items.isEmpty {
                    Text(l10n("notifications.empty"))
                        .fanousFont(.body)
                        .foregroundStyle(Fanous.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(FanousScale.spacingLg)
                        .fanousMaterial(.card) { .rounded($0.lg) }
                } else {
                    ForEach(items) { item in
                        // The read toggle sits beside the row, not inside its button, as the web's NotificationRow.
                        HStack(alignment: .top, spacing: 0) {
                            if let target = item.actionUrl, let onOpenItem {
                                Button {
                                    // Opening an unread notification reads it, as on the web.
                                    if !item.isRead { Task { await setRead(true, item.id) } }
                                    dismiss()
                                    onOpenItem(.init(action: target, id: item.id, key: item.notificationKey))
                                } label: {
                                    row(item)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("notification-\(item.id)")
                            } else {
                                row(item)
                            }
                            readToggle(item)
                                .padding(.top, FanousScale.spacingSm)
                                .padding(.trailing, FanousScale.spacingSm)
                        }
                        .fanousMaterial(.card) { .rounded($0.md) }
                    }
                }
            }
        }

        private var quietHoursSection: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(l10n("notifications.quiet.title"))
                    .fanousFont(.title)
                    .fontWeight(.bold)
                    .foregroundStyle(Fanous.textPrimary)

                Toggle(
                    l10n("notifications.quiet.daily"),
                    isOn: Binding(
                        get: { quietHours.enabled },
                        set: { value in
                            var next = quietHours
                            next.enabled = value
                            if next.timezone.isEmpty || next.timezone == "UTC" {
                                next.timezone = TimeZone.current.identifier
                            }
                            saveQuietHours(next)
                        })
                )
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityIdentifier("quiet-daily-toggle")

                HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                    QuietTimePicker(
                        title: l10n("notifications.quiet.start"),
                        identifier: "quiet-start-picker",
                        minutes: Self.availableStartMinutes(excluding: quietHours.endMinute, current: quietHours.startMinute),
                        selection: Binding(
                            get: { quietHours.startMinute },
                            set: { value in
                                guard value != quietHours.endMinute else { return }
                                var next = quietHours
                                next.startMinute = value
                                saveQuietHours(next)
                            })
                    )
                    QuietTimePicker(
                        title: l10n("notifications.quiet.end"),
                        identifier: "quiet-end-picker",
                        minutes: Self.availableEndMinutes(excluding: quietHours.startMinute, current: quietHours.endMinute),
                        selection: Binding(
                            get: { quietHours.endMinute },
                            set: { value in
                                guard value != quietHours.startMinute else { return }
                                var next = quietHours
                                next.endMinute = value
                                saveQuietHours(next)
                            })
                    )
                }

                // Hidden until Epic 21.1 supplies non-empty locally computed prayer windows on this device.
                if !localPrayerWindows.isEmpty {
                    Toggle(
                        l10n("notifications.quiet.prayer"),
                        isOn: Binding(
                            get: { quietHours.prayerQuietEnabled },
                            set: { value in
                                var next = quietHours
                                next.prayerQuietEnabled = value
                                next.prayerWindows = Array(localPrayerWindows.prefix(5))
                                saveQuietHours(next)
                            })
                    )
                    .foregroundStyle(Fanous.textPrimary)
                    .accessibilityIdentifier("quiet-prayer-toggle")
                }

                Text(l10n("notifications.quiet.note"))
                    .fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FanousScale.spacingLg)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .accessibilityIdentifier("notifications-quiet-section")
        }

        private func load() async {
            loaded = false
            loadFailed = false
            do {
                let (list, counts) = try await service.list(limit: 20)
                onBadgeUpdate(counts)
                items = list
                if !list.isEmpty, let (cleared, readIDs) = try? await service.markSeen(ids: list.map(\.id)) {
                    onBadgeUpdate(cleared)
                    if !readIDs.isEmpty {
                        let readSet = Set(readIDs)
                        for index in items.indices where readSet.contains(items[index].id) { items[index].isRead = true }
                    }
                }
            } catch {
                loadFailed = true
            }
            if quietHoursEnabled, let fetchedQuiet = try? await service.quietHours() {
                var resolved = fetchedQuiet
                if resolved.timezone.isEmpty || resolved.timezone == "UTC" {
                    resolved.timezone = TimeZone.current.identifier
                }
                quietHours = resolved
                quietHoursLoaded = true
            }
            loaded = true
            collaborationNotices = (try? await service.collaborationNotices()) ?? nil
        }

        private func saveQuietHours(_ next: NotificationQuietHours) {
            guard next.startMinute != next.endMinute else { return }
            let previous = quietHours
            quietHours = next
            Task {
                do {
                    quietHours = try await service.updateQuietHours(next)
                } catch {
                    quietHours = previous
                }
            }
        }
    }

    extension NotificationsSheetView {
        fileprivate func row(_ item: NotificationEntry) -> some View {
            HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                Circle()
                    .fill(Fanous.primary)
                    .opacity(item.isRead ? 0 : 1)
                    .frame(width: 8, height: 8)
                    // Level with the title's first line.
                    .padding(.top, 10)
                    .accessibilityLabel(l10n("notifications.unread"))
                    .accessibilityHidden(item.isRead)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.localizedTitle(for: item, l10n: l10n))
                        .fanousFont(.body)
                        .fontWeight(item.isRead ? .regular : .semibold)
                        .foregroundStyle(Fanous.textPrimary)
                    Text(DisplayFormat.notificationTime(item.createdAt, l10n))
                        .fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(FanousScale.spacingMd)
            .contentShape(Rectangle())
        }

        /// The web row's Mark as read / Mark as unread button (`NotificationRow`).
        fileprivate func readToggle(_ item: NotificationEntry) -> some View {
            let label = l10n(item.isRead ? "notifications.markUnread" : "notifications.markRead")
            return Button {
                Task { await setRead(!item.isRead, item.id) }
            } label: {
                Image(systemName: item.isRead ? "envelope" : "checkmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Fanous.textMuted)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityIdentifier(item.isRead ? "notifications-mark-unread" : "notifications-mark-read")
        }

        fileprivate func setRead(_ read: Bool, _ id: String) async {
            guard let badge = try? await service.setRead(read, ids: [id]) else { return }
            onBadgeUpdate(badge)
            for index in items.indices where items[index].id == id { items[index].isRead = read }
        }

        /// Half-hour options plus any stored off-grid minute (web's `buildQuietMinuteOptions(extra)`), sorted.
        public static func quietMinuteOptions(including extra: [Int] = []) -> [Int] {
            var set = Set(stride(from: 0, to: 1440, by: 30))
            for minute in extra where (0..<1440).contains(minute) { set.insert(minute) }
            return set.sorted()
        }

        /// Options for the start, keeping the stored `current` value even off the half-hour grid, and excluding the
        /// opposite boundary so start == end (rejected with 400 by the server) cannot be chosen.
        public static func availableStartMinutes(excluding endMinute: Int, current: Int? = nil) -> [Int] {
            quietMinuteOptions(including: current.map { [$0] } ?? []).filter { $0 != endMinute }
        }

        public static func availableEndMinutes(excluding startMinute: Int, current: Int? = nil) -> [Int] {
            quietMinuteOptions(including: current.map { [$0] } ?? []).filter { $0 != startMinute }
        }

    }

    #if os(macOS)
        /// The Mac sheet's Done bar on the page's colour: the sheet's own toolbar draws a system bar instead (white, or
        /// grey in dark mode).
        private struct NotificationsDoneBar: View {
            @Environment(\.l10n) private var l10n
            @Environment(\.dismiss) private var dismiss

            var body: some View {
                HStack {
                    Spacer()
                    Button(l10n("common.done")) { dismiss() }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("notifications-done")
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingMd)
                .background(Fanous.background)
                .overlay(alignment: .top) { Rectangle().fill(Fanous.divider).frame(height: 1) }
            }
        }
    #endif

    /// One quiet-hours time picker. A menu-style `Picker` on iOS/iPadOS draws only its value, so the
    /// "From"/"Until" label is shown above it (as on the web); the Mac keeps the picker's own inline label.
    private struct QuietTimePicker: View {
        @Environment(\.l10n) private var l10n
        let title: String
        let identifier: String
        let minutes: [Int]
        let selection: Binding<Int>

        var body: some View {
            let picker = Picker(title, selection: selection) {
                ForEach(minutes, id: \.self) { minute in
                    Text(DisplayFormat.minuteOfDay(minute, l10n.language)).tag(minute)
                }
            }
            #if os(iOS)
                let value = DisplayFormat.minuteOfDay(selection.wrappedValue, l10n.language)
                VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                    Text(title)
                        .fanousFont(.label)
                        .foregroundStyle(Fanous.textPrimary)
                        .accessibilityHidden(true)
                    // A plain menu label, not the menu picker's button, so the time sits flush under its label.
                    Menu {
                        picker.pickerStyle(.inline)
                    } label: {
                        // Baseline-aligned, not centred: the time's line box is taller than its glyphs, so
                        // centring dropped the chevron below the text.
                        HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingXs) {
                            Text(value).fanousFont(.body)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(Fanous.link)
                    }
                    .accessibilityLabel(title)
                    .accessibilityValue(value)
                    .accessibilityIdentifier(identifier)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            #else
                picker.accessibilityIdentifier(identifier)
            #endif
        }
    }
#endif
