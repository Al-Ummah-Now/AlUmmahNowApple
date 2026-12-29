import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNFeatures

struct NotificationsParityTests {
    /// Every key in `AlUmmahNow/packages/shared-types/src/notifications.ts` (`NOTIFICATION_KEYS`).
    static let allServerNotificationKeys: [String] = [
        "newVideo", "newPost", "liveStarted", "liveSoon", "premiereCancelled",
        "commentReply", "newComment", "newSubscriber", "postCommentHeld", "videoCommentHeld", "commentEditHeld",
        "uploadReady", "uploadFailed", "accountWarning",
        "reviewApproved", "reviewRejected", "reviewNeeded", "youtubeImportFinished",
        "channelInviteReceived", "channelInviteAccepted", "channelRoleChanged",
        "channelMemberRemoved", "channelMemberLeft",
        "tierRequestApproved", "tierRequestDeclined", "tierRequestReceived", "tierChanged",
        "channelMovedIn", "channelMovedOutByTeam", "channelMovedOutByTeamWithReason",
        "channelHandleChangedByTeam", "channelDesignResetByTeam", "channelMoveOffered", "channelMoveAccepted",
        "channelMoveDeclined", "channelMoveCancelled", "channelMoveStopped",
        "collaborationInvited", "collaborationAccepted", "collaborationDeclined", "collaborationWithdrawn",
        "collaborationRemoved", "collaborationRemovedByTeam", "collaborationCancelledByTeam", "collaborationFileReplaced",
        "collaborationAudienceChanged", "collaborationTakenDown",
    ]

    @Test func serverKeyListMatchesNotificationKeysCount() {
        #expect(Self.allServerNotificationKeys.count == 47)
        #expect(Set(Self.allServerNotificationKeys).count == 47)
    }

    @Test func everyServerNotificationKeyIsLocalizedInEnAndAr() {
        for language in [AppLanguage.en, .ar] {
            let l10n = L10n(language)
            for key in Self.allServerNotificationKeys {
                let inboxKey = "notifications.item.\(key)"
                let pushKey = "notification.\(key)"
                let inboxValue = l10n(inboxKey)
                let pushValue = l10n(pushKey)
                #expect(!inboxValue.hasPrefix("⟦") && inboxValue != inboxKey, "Missing \(inboxKey) in \(language.rawValue)")
                #expect(!pushValue.hasPrefix("⟦") && pushValue != pushKey, "Missing \(pushKey) in \(language.rawValue)")
            }
        }
    }

    #if os(iOS) || os(macOS)
        /// The sentence names both channels and the video, in the reader's language.
        @MainActor
        @Test(arguments: Self.allServerNotificationKeys.filter { $0.hasPrefix("collaboration") })
        func aCollaborationNoticeSaysWhoAndWhat(key: String) {
            let entry = NotificationEntry(
                id: "n", category: "collaborations", notificationType: "system", notificationKey: key, title: "",
                params: [
                    "ownerChannel": "Owner", "ownerChannel_ar": "المالك", "channel": "Guest", "channel_ar": "الضيف",
                    "videoTitle": "Title", "videoTitle_ar": "العنوان", "reason": "Why",
                ], actionUrl: "/studio/collaborations/c1", createdAt: .now)
            let en = NotificationsSheetView.localizedTitle(for: entry, l10n: L10n(.en))
            let ar = NotificationsSheetView.localizedTitle(for: entry, l10n: L10n(.ar))
            #expect(en.contains("Guest") && en.contains("Title") && !en.contains("%"), "\(en)")
            // Each name stands between marks that keep its direction (U+2066 … U+2069).
            let plain = String(String.UnicodeScalarView(ar.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) }))
            #expect(plain.contains("الضيف") && plain.contains("«العنوان»") && !plain.contains("%"), "\(ar)")
        }

        @MainActor
        @Test func quietHoursPickersForbidEqualStartAndEnd() {
            #expect(!NotificationsSheetView.availableStartMinutes(excluding: 360).contains(360))
            #expect(!NotificationsSheetView.availableEndMinutes(excluding: 1320).contains(1320))
            #expect(NotificationsSheetView.availableStartMinutes(excluding: 360).count == 47)
            #expect(NotificationsSheetView.availableEndMinutes(excluding: 1320).count == 47)
        }

        @MainActor
        @Test func quietHoursPickersKeepAnOffGridStoredMinute() {
            let starts = NotificationsSheetView.availableStartMinutes(excluding: 360, current: 1325)
            #expect(starts.contains(1325))
            #expect(starts.count == 48)
            #expect(starts == starts.sorted())
            let ends = NotificationsSheetView.availableEndMinutes(excluding: 1325, current: 415)
            #expect(ends.contains(415))
            #expect(!ends.contains(1325))
        }
    #endif
}
