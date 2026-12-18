#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Toolbar ShareLink button sharing `alummahnow.link/v/<id>` (`AlUmmahNowApple#31`).
    public struct WatchShareButton: View {
        @Environment(\.l10n) private var l10n
        let url: URL

        public init(url: URL) {
            self.url = url
        }

        public init(environment: AppEnvironment, videoID: String, startSeconds: Int? = nil, language: AppLanguage = .en) {
            let fallback = environment.webBaseURL
                .appending(path: "/\(language.rawValue)/video")
                .appending(component: videoID)
            self.url =
                ShortLinks.shareURL(
                    for: .video(videoID), siteOrigin: environment.apiBaseURL, fallback: fallback,
                    language: language, isPrivate: false, startSeconds: startSeconds) ?? fallback
        }

        public var body: some View {
            ShareLink(item: url) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Fanous.part(\.navIcon))
                    .accessibilityLabel(l10n("common.share"))
            }
            .accessibilityIdentifier("watch-share")
        }
    }

    /// Header notification bell showing `unseenCount` capped at `9+` / `٩+` (`Core#40`).
    public struct NotificationBellButton: View {
        @Environment(\.l10n) private var l10n
        let unseenCount: Int
        let action: () -> Void

        public init(unseenCount: Int, action: @escaping () -> Void) {
            self.unseenCount = unseenCount
            self.action = action
        }

        public var body: some View {
            Button(action: action) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Fanous.part(\.navIcon))
                        .padding(4)
                    if let badge = DisplayFormat.badgeCap9(unseenCount, l10n.language) {
                        Text(badge)
                            .fanousFont(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(Fanous.onPrimary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Fanous.primary))
                            .accessibilityIdentifier("notifications-badge")
                    }
                }
            }
            .accessibilityLabel(l10n("notifications.title"))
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
        let onBadgeUpdate: (NotificationBadge) -> Void

        @State private var items: [NotificationEntry] = []
        @State private var quietHours = NotificationQuietHours()
        @State private var loaded = false
        @State private var loadFailed = false
        @State private var quietHoursLoaded = false

        private static let halfHours = stride(from: 0, to: 1440, by: 30).map { $0 }

        public init(
            service: any NotificationsServicing,
            quietHoursEnabled: Bool = false,
            localPrayerWindows: [PrayerQuietWindow] = [],
            onBadgeUpdate: @escaping (NotificationBadge) -> Void
        ) {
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
                video = iso(param("videoTitle"))
                let rawStream = param("streamTitle")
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
            }
        }

        private static func formattedMessage(for item: NotificationEntry, l10n: L10n) -> String? {
            let p = FormattedParams(item: item, language: l10n.language)
            return formattedMediaMessage(key: item.notificationKey, p: p, l10n: l10n)
                ?? formattedChannelOrTierMessage(key: item.notificationKey, p: p, l10n: l10n)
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
                    }
                    .padding(FanousScale.spacingLg)
                }
                .fanousPage()
                .navigationTitle(l10n("notifications.title"))
                #if os(iOS) || os(macOS)
                    .fanousHeaderBar()
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(l10n("common.done")) { dismiss() }
                    }
                }
            }
            .task { await load() }
        }

        private var inboxSection: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                if !items.isEmpty {
                    HStack {
                        Spacer()
                        Button(l10n("notifications.markAllRead")) {
                            Task {
                                if let badge = try? await service.markAllRead() {
                                    onBadgeUpdate(badge)
                                    let now = Date.now
                                    items = items.map {
                                        var copy = $0
                                        copy.readAt = copy.readAt ?? now
                                        return copy
                                    }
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
                        HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                            Circle()
                                .fill(Fanous.primary)
                                .opacity(item.isRead ? 0 : 1)
                                .frame(width: 8, height: 8)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Self.localizedTitle(for: item, l10n: l10n))
                                    .fanousFont(.body)
                                    .fontWeight(item.isRead ? .regular : .semibold)
                                    .foregroundStyle(Fanous.textPrimary)
                                Text(DisplayFormat.shortDay(item.createdAt, l10n.language))
                                    .fanousFont(.caption)
                                    .foregroundStyle(Fanous.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(FanousScale.spacingMd)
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

                HStack(spacing: FanousScale.spacingMd) {
                    Picker(
                        l10n("notifications.quiet.start"),
                        selection: Binding(
                            get: { quietHours.startMinute },
                            set: { value in
                                guard value != quietHours.endMinute else { return }
                                var next = quietHours
                                next.startMinute = value
                                saveQuietHours(next)
                            })
                    ) {
                        ForEach(
                            Self.availableStartMinutes(excluding: quietHours.endMinute, current: quietHours.startMinute),
                            id: \.self
                        ) { minute in
                            Text(DisplayFormat.minuteOfDay(minute, l10n.language)).tag(minute)
                        }
                    }
                    Picker(
                        l10n("notifications.quiet.end"),
                        selection: Binding(
                            get: { quietHours.endMinute },
                            set: { value in
                                guard value != quietHours.startMinute else { return }
                                var next = quietHours
                                next.endMinute = value
                                saveQuietHours(next)
                            })
                    ) {
                        ForEach(
                            Self.availableEndMinutes(excluding: quietHours.startMinute, current: quietHours.endMinute),
                            id: \.self
                        ) { minute in
                            Text(DisplayFormat.minuteOfDay(minute, l10n.language)).tag(minute)
                        }
                    }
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
            .padding(FanousScale.spacingLg)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .accessibilityIdentifier("notifications-quiet-section")
        }

        private func load() async {
            loaded = false
            loadFailed = false
            do {
                let (list, _) = try await service.list(limit: 20)
                items = list
                if !list.isEmpty, let (cleared, readIDs) = try? await service.markSeen(ids: list.map(\.id)) {
                    onBadgeUpdate(cleared)
                    if !readIDs.isEmpty {
                        let readSet = Set(readIDs)
                        let now = Date.now
                        items = items.map {
                            guard readSet.contains($0.id) else { return $0 }
                            var copy = $0
                            copy.readAt = copy.readAt ?? now
                            return copy
                        }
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
        }

        /// Half-hour options plus any stored off-grid minute (web's `buildQuietMinuteOptions(extra)`), sorted.
        public static func quietMinuteOptions(including extra: [Int] = []) -> [Int] {
            var set = Set(halfHours)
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
#endif
